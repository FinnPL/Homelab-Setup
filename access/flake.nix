# What an admin machine needs to reach the homelab.
# Use it as github:FinnPL/Homelab-Setup?dir=access
{
  description = "Homelab access: Home Manager module and the homelab command";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";

  outputs = {
    self,
    nixpkgs,
  }: let
    systems = ["x86_64-linux" "aarch64-linux" "aarch64-darwin"];
    forAllSystems = f:
      nixpkgs.lib.genAttrs systems (system:
        f (import nixpkgs {
          inherit system;
          config.allowUnfreePredicate = pkg: nixpkgs.lib.getName pkg == "vault-bin";
        }));
  in {
    # imports = [inputs.homelab.homeManagerModules.default];
    homeManagerModules = {
      access = ./home-manager.nix;
      default = self.homeManagerModules.access;
    };

    # nix run "github:FinnPL/Homelab-Setup?dir=access" -- status
    packages = forAllSystems (pkgs: {
      homelab = pkgs.callPackage ./package.nix {};
      default = self.packages.${pkgs.stdenv.hostPlatform.system}.homelab;
    });

    formatter = forAllSystems (pkgs: pkgs.alejandra);
  };
}
