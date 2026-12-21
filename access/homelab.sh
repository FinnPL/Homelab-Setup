# shellcheck shell=bash
# homelab: short-lived access to the Homelab-Setup clusters and hosts, issued by Vault.
#
#   homelab login                  Vault login (vault CLI, with MFA) and write the kube/talos configs
#   homelab status                 Show what is valid and for how long
#   homelab kube-credential C R    kubectl exec plugin: a certificate for cluster C, role R (admin|reader)
#   homelab talos-refresh          Renew Talos client certificates that run out within 10 minutes
#   homelab ssh-cert R             Renew the SSH certificate for Vault role R (fplnet|homelab)

VAULT_ADDR=${VAULT_ADDR:-https://vault.cloud.lippok.dev}
STATE=${XDG_STATE_HOME:-$HOME/.local/state}/homelab
TOKEN_FILE=$HOME/.vault-token
CLUSTERS_JSON=${CLUSTERS_JSON:?set by package.nix}
KUBECONFIG_OUT=$HOME/.kube/homelab.yaml
TALOSCONFIG_OUT=$HOME/.talos/homelab.yaml
SSH_KEY=$HOME/.ssh/homelab_vault
CERT_TTL=8h
RENEW_MARGIN=600

die() {
  echo "homelab: $*" >&2
  exit 1
}

init_state() {
  mkdir -p "$STATE"
  chmod 700 "$STATE"
}

token() {
  [[ -s $TOKEN_FILE ]] || die "no Vault token, run: homelab login"
  cat "$TOKEN_FILE"
}

vault_api() {
  # vault_api METHOD PATH [JSON]
  local method=$1 path=$2 body=${3:-}
  local args=(-sS --fail-with-body -X "$method" -H "X-Vault-Token: $(token)")
  [[ -n $body ]] && args+=(-H "Content-Type: application/json" --data-binary "$body")
  curl "${args[@]}" "$VAULT_ADDR/v1/$path"
}

token_valid() {
  [[ -s $TOKEN_FILE ]] && vault_api GET auth/token/lookup-self > /dev/null 2>&1
}

vault_login() {
  if token_valid; then
    echo "Vault token is valid."
    return
  fi
  local user
  read -rp "Vault username [${HOMELAB_VAULT_USER:-$USER}]: " user
  user=${user:-${HOMELAB_VAULT_USER:-$USER}}
  # The vault CLI prompts for the password and any login MFA (TOTP, push), and writes ~/.vault-token.
  VAULT_ADDR=$VAULT_ADDR vault login -no-print -method=userpass username="$user" || die "Vault login failed"
  echo "Logged in to Vault as $user."
}

# base64 of a PEM file on one line, as kubeconfig and talosconfig want it.
b64() { base64 < "$1" | tr -d '\n'; }

clusters() { jq -r 'keys[]' "$CLUSTERS_JSON"; }

cluster() {
  jq -ce --arg c "$1" '.[$c]' "$CLUSTERS_JSON" || die "unknown cluster $1 (known: $(clusters | paste -sd ' ' -))"
}

keep_context() {
  local file=$1 names=$2 current
  current=$(yq -r '.["current-context"] // .context // ""' "$file" 2> /dev/null || true)
  if [[ -n $current ]] && jq -e --arg c "$current" 'index($c)' <<< "$names" > /dev/null; then
    echo "$current"
  else
    jq -r '.[0]' <<< "$names"
  fi
}

write_kubeconfig() {
  local cas='{}' c names
  for c in $(clusters); do
    cas=$(jq --arg c "$c" --arg ca "$(b64 "$(cluster "$c" | jq -r .k8s_ca)")" '. + {($c): $ca}' <<< "$cas")
  done
  names=$(jq -c '[keys[] | ., "\(.)-reader"]' "$CLUSTERS_JSON")
  mkdir -p "$(dirname "$KUBECONFIG_OUT")"
  jq --argjson cas "$cas" --arg current "$(keep_context "$KUBECONFIG_OUT" "$names")" '
    def user($c; $role): {name: "\($c)-\($role)", user: {exec: {
      apiVersion: "client.authentication.k8s.io/v1",
      command: "homelab", args: ["kube-credential", $c, $role], interactiveMode: "Never"}}};
    to_entries as $cl | {
      apiVersion: "v1", kind: "Config", "current-context": $current,
      clusters: [$cl[] | {name: .key, cluster: {server: .value.server, "certificate-authority-data": $cas[.key]}}],
      users: [$cl[] | user(.key; "admin"), user(.key; "reader")],
      contexts: [$cl[] | {name: .key, context: {cluster: .key, user: "\(.key)-admin"}},
                         {name: "\(.key)-reader", context: {cluster: .key, user: "\(.key)-reader"}}]
    }' "$CLUSTERS_JSON" | (umask 077 && yq -P > "$KUBECONFIG_OUT")
  echo "Wrote $KUBECONFIG_OUT (contexts: $(jq -r 'join(" ")' <<< "$names"))."
}

# issue CLUSTER API ROLE
issue() {
  local c=$1 api=$2 role=$3 cache=$STATE/$1-$2-$3.json now mount
  now=$(date +%s)
  if [[ -s $cache ]] && (($(jq -r .expiration "$cache") - now > RENEW_MARGIN)); then
    cat "$cache"
    return
  fi
  mount=$(cluster "$c" | jq -r --arg api "$api" '.pki[$api]')
  local body response
  body=$(jq -n --arg cn "$USER@$(hostname -s)" --arg ttl "$CERT_TTL" '{common_name: $cn, ttl: $ttl}')
  response=$(vault_api POST "$mount/issue/$role" "$body") || die "Vault did not issue a $mount $role certificate: $response"
  (umask 077 && jq '.data | {certificate, private_key, expiration}' <<< "$response" > "$cache")
  cat "$cache"
}

kube_credential() {
  local c=${1:?cluster} role=${2:-admin} cred
  init_state
  cred=$(issue "$c" k8s "$role")
  jq '{
    apiVersion: "client.authentication.k8s.io/v1",
    kind: "ExecCredential",
    status: {
      clientCertificateData: .certificate,
      clientKeyData: .private_key,
      expirationTimestamp: (.expiration | todate)
    }
  }' <<< "$cred"
}

talos_refresh() {
  init_state
  local c cache before after changed="" contexts='{}' names
  for c in $(clusters); do
    cache=$STATE/$c-talos-admin.json
    before=$(jq -r '.expiration // 0' "$cache" 2> /dev/null || echo 0)
    # One unreachable cluster or role must not block the others.
    (issue "$c" talos admin > /dev/null) || continue
    after=$(jq -r .expiration "$cache")
    [[ $before == "$after" ]] || changed=1
    contexts=$(jq --arg c "$c" --argjson cl "$(cluster "$c")" --arg ca "$(b64 "$(cluster "$c" | jq -r .talos_ca)")" \
      --slurpfile k "$cache" '. + {($c): {
        endpoints: $cl.endpoints, nodes: $cl.nodes, ca: $ca,
        crt: ($k[0].certificate | @base64), key: ($k[0].private_key | @base64)
      }}' <<< "$contexts")
  done
  names=$(jq -c 'keys' <<< "$contexts")
  [[ $names == "[]" ]] && return 1
  if [[ -s $TALOSCONFIG_OUT && -z $changed ]] &&
    [[ $(yq -o=json -I=0 '.contexts | keys | sort' "$TALOSCONFIG_OUT" 2> /dev/null) == "$names" ]]; then
    return 0
  fi
  mkdir -p "$(dirname "$TALOSCONFIG_OUT")"
  jq -n --arg current "$(keep_context "$TALOSCONFIG_OUT" "$names")" --argjson contexts "$contexts" \
    '{context: $current, contexts: $contexts}' | (umask 077 && yq -P > "$TALOSCONFIG_OUT")
}

ssh_cert() {
  local role=$1 cert=${SSH_KEY}-$1-cert.pub expiry=$STATE/ssh-$1.expiry now
  init_state
  now=$(date +%s)
  if [[ -s $cert && -s $expiry ]] && (($(cat "$expiry") - now > 60)); then
    return 0
  fi
  [[ -s $SSH_KEY ]] || ssh-keygen -q -t ed25519 -N "" -C "homelab-$USER@$(hostname -s)" -f "$SSH_KEY"
  local body response
  body=$(jq -n --rawfile pk "$SSH_KEY.pub" '{public_key: $pk}')
  if ! response=$(vault_api PUT "ssh-client-signer/sign/$role" "$body" 2> /dev/null); then
    echo "homelab: could not get an SSH certificate for $role (run: homelab login)" >&2
    return 0
  fi
  jq -r '.data.signed_key' <<< "$response" > "$cert"
  echo $((now + 3600)) > "$expiry"
}

status() {
  init_state
  if token_valid; then
    echo "Vault token: valid, $(vault_api GET auth/token/lookup-self | jq -r '.data.ttl')s left"
  else
    echo "Vault token: missing or expired (homelab login)"
  fi
  jq -r 'to_entries[] | "Cluster \(.key): \(.value.server)"' "$CLUSTERS_JSON"
  local f now exp
  now=$(date +%s)
  for f in "$STATE"/*.json "$STATE"/*.expiry; do
    [[ -e $f ]] || continue
    if [[ $f == *.json ]]; then exp=$(jq -r .expiration "$f"); else exp=$(cat "$f"); fi
    printf '%-30s %s\n' "$(basename "$f")" "$(((exp - now) / 60)) min left"
  done
}

case ${1:-} in
  login)
    init_state
    vault_login
    write_kubeconfig
    talos_refresh || die "no Talos certificate could be issued"
    echo "Wrote $TALOSCONFIG_OUT (contexts: $(yq -r '.contexts | keys | join(" ")' "$TALOSCONFIG_OUT"))."
    echo "Switch with: kubectx NAME, talosctl config context NAME. Certificates renew on use."
    ;;
  status) status ;;
  kube-credential) kube_credential "${2:?cluster}" "${3:-admin}" ;;
  talos-refresh) talos_refresh ;;
  ssh-cert) ssh_cert "${2:?role}" ;;
  *)
    echo "usage: homelab {login|status|kube-credential CLUSTER ROLE|talos-refresh|ssh-cert ROLE}"
    exit 1
    ;;
esac
