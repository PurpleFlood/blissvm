{
  lib,
  writeShellApplication,
  symlinkJoin,
  runCommand,
  qemu_kvm,
  android-tools,
  coreutils,
  gnugrep,
  socat,
}:

let
  version = "0.3.0";

  # Le script garde sa ligne « #! » pour fonctionner seul, sans Nix ;
  # writeShellApplication ajoute la sienne, on retire donc la première ligne.
  scriptText = lib.concatStringsSep "\n" (
    lib.drop 1 (lib.splitString "\n" (builtins.readFile ../blissvm.sh))
  );

  script = writeShellApplication {
    name = "blissvm";
    runtimeInputs = [
      qemu_kvm
      android-tools
      coreutils
      gnugrep
      socat
    ];
    text = scriptText;
  };

  desktopEntry = runCommand "blissvm-desktop" { } ''
    install -Dm644 ${../blissvm.desktop} $out/share/applications/blissvm.desktop
  '';
in
symlinkJoin {
  name = "blissvm-${version}";
  inherit version;
  paths = [
    script
    desktopEntry
  ];
  meta = {
    description = "BlissOS (Android) dans une VM QEMU/KVM avec rendu 3D accéléré";
    license = lib.licenses.mit;
    mainProgram = "blissvm";
    platforms = [ "x86_64-linux" ];
  };
}
