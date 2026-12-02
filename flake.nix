{
  description = "blissvm — BlissOS (Android) dans une VM QEMU/KVM avec rendu 3D accéléré";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      systems = [ "x86_64-linux" ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
    in
    {
      packages = forAllSystems (pkgs: rec {
        blissvm = pkgs.callPackage ./nix/package.nix { };
        default = blissvm;
      });

      apps = forAllSystems (pkgs: {
        default = {
          type = "app";
          program = "${self.packages.${pkgs.stdenv.hostPlatform.system}.default}/bin/blissvm";
          meta.description = "Lancer BlissOS dans une VM accélérée";
        };
      });

      overlays.default = final: _prev: {
        blissvm = final.callPackage ./nix/package.nix { };
      };

      nixosModules.default = import ./nix/module.nix self;

      checks = forAllSystems (pkgs: {
        blissvm = self.packages.${pkgs.stdenv.hostPlatform.system}.default;
      });

      formatter = forAllSystems (pkgs: pkgs.nixfmt);
    };
}
