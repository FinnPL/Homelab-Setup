# access

Short-lived access to the homelab from an admin machine: a Home Manager module and the `homelab` command.
Vault issues every certificate, and they renew on use.

```nix
# flake input: homelab = { url = "github:FinnPL/Homelab-Setup?dir=access"; inputs.nixpkgs.follows = "nixpkgs"; };
imports = [inputs.homelab.homeManagerModules.default];
```

The machine's nixpkgs must allow unfree packages (`vault-bin` is BSL).
Without Home Manager: `nix run "github:FinnPL/Homelab-Setup?dir=access" -- status`.

## Use

```sh
homelab login                       # Vault password + TOTP, then writes the kube/talos configs
kubectl get nodes                   # certificates come by themselves from here on
talosctl -n 10.10.1.60 version
ssh nfs
homelab status                      # Vault token and certificate lifetimes
```

Run `homelab login` when the Vault token runs out.

| Tool | Config | Certificate |
|:-----|:-------|:------------|
| `kubectl` | `~/.kube/homelab.yaml`, contexts `<site>` (admin) and `<site>-reader` | `pki-k8s`, 8h, group `homelab:admins` / `homelab:readers` |
| `talosctl` | `~/.talos/homelab.yaml`, context `<site>` | `pki-talos` admin, 8h |
| `ssh` | `~/.ssh/config`, every host by name, DNS name or IP | `ssh-client-signer` role `fplnet` (routers) or `homelab` (Vieta hosts with `"vaultSsh": true`), 1h |

Host keys are trusted through the Vault host CA (`~/.ssh/known_hosts.homelab`).

## Switching clusters

Kubernetes and Talos keep their own current context; both are files, so a switch holds in every terminal.

```sh
kubectx minerva

talosctl config context minerva
kubectl --context vieta-reader get pods -A
```
