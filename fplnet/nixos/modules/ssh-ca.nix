# PK of the Vault ssh-client-signer user CA.
# Refresh with: curl -sf https://vault.cloud.lippok.dev/v1/ssh-client-signer/public_key
{inventory, ...}: {
  environment.etc."ssh/vault_user_ca.pub".source = ../../../inventory/trust/vault_user_ca.pub;

  # A certificate logs in as root only with this site's principal.
  environment.etc."ssh/auth_principals/root" = {
    text = builtins.concatStringsSep "\n" ["root" inventory.fplnet.sshPrincipal] + "\n";
    mode = "0444";
  };

  # Break-glass: PIN and touch on the YubiKey.
  users.users.root.openssh.authorizedKeys.keys = map (k: "verify-required ${k}") inventory.adminKeys;

  services.openssh.settings = {
    TrustedUserCAKeys = "/etc/ssh/vault_user_ca.pub";
    AuthorizedPrincipalsFile = "/etc/ssh/auth_principals/%u";

    # CI writes the file at runtime, it is absent on a fresh host.
    HostCertificate = "/etc/ssh/ssh_host_ed25519_key-cert.pub";
  };
}
