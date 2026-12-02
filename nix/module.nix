self:
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.programs.blissvm;
in
{
  options.programs.blissvm = {
    enable = lib.mkEnableOption "blissvm, BlissOS (Android) dans une VM QEMU/KVM accélérée";

    package = lib.mkOption {
      type = lib.types.package;
      default = self.packages.${pkgs.stdenv.hostPlatform.system}.default;
      defaultText = lib.literalExpression "blissvm.packages.\${system}.default";
      description = "Paquet blissvm à installer.";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ cfg.package ];
    # Le rendu 3D de la VM passe par le pilote OpenGL de l'hôte.
    hardware.graphics.enable = lib.mkDefault true;
  };
}
