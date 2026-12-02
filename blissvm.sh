#!/usr/bin/env bash
# blissvm — BlissOS (Android) dans une machine virtuelle QEMU/KVM accélérée.
#
# Rendu 3D par la carte graphique de l'hôte (virtio-gpu + virgl), affichage
# direct SDL/GTK en OpenGL (pas de Spice ni de libvirt), souris « tablette »
# avec le curseur de l'hôte, ADB redirigé sur 127.0.0.1.
set -euo pipefail

VERSION="0.3.0"
PROG="blissvm"

DATA_DIR="${BLISSVM_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/blissvm}"
CONFIG_FILE="${BLISSVM_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/blissvm/config}"
QEMU="${BLISSVM_QEMU:-qemu-system-x86_64}"
QEMU_IMG="${BLISSVM_QEMU_IMG:-qemu-img}"

# ── Réglages par défaut (modifiables dans le fichier de configuration) ──────
RAM="6G"              # mémoire de la VM
CPUS="4"              # nombre de cœurs
WIDTH="1920"          # résolution d'Android
HEIGHT="1080"
FULLSCREEN="1"        # 1 = plein écran au lancement (Ctrl+Alt+F pour basculer)
DISPLAY_BACKEND="sdl" # sdl ou gtk
AUDIO="auto"          # auto, pipewire, pa, alsa ou none
POINTER="tablet"      # tablet (curseur libre) ou mouse (souris capturée, pour XtMapper)
ADB_PORT="5590"       # port ADB sur l'hôte (hors de la plage 5555-5585 des émulateurs)
HIDE_HYPERVISOR="1"   # 1 = masque la VM aux applis (certains jeux refusent sinon)
DISK_SIZE="64G"       # taille du disque créé par « blissvm init »
EXTRA_ARGS=""         # arguments QEMU supplémentaires

if [[ -f "$CONFIG_FILE" ]]; then
  # shellcheck source=/dev/null
  . "$CONFIG_FILE"
fi

DISK="$DATA_DIR/disk.qcow2"
ISO_LINK="$DATA_DIR/install.iso"
PIDFILE="$DATA_DIR/qemu.pid"
MONITOR="$DATA_DIR/monitor.sock"

# ── Outils ──────────────────────────────────────────────────────────────────
info() { printf '\033[1;34m::\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m!!\033[0m %s\n' "$*" >&2; }
die() {
  printf '\033[1;31merreur :\033[0m %s\n' "$*" >&2
  exit 1
}

# QEMU sépare les options par des virgules : il faut les doubler dans les chemins.
esc() { printf '%s' "${1//,/,,}"; }

need() {
  command -v "$1" >/dev/null 2>&1 || die "commande introuvable : $1 ($2)"
}

check_kvm() {
  [[ -e /dev/kvm ]] || die "/dev/kvm absent : active la virtualisation (Intel VT-x / AMD-V) dans le BIOS et charge le module kvm."
  [[ -r /dev/kvm && -w /dev/kvm ]] || die "pas d'accès à /dev/kvm : ajoute ton utilisateur au groupe « kvm » puis reconnecte-toi."
}

is_running() {
  local pid
  [[ -f "$PIDFILE" ]] || return 1
  pid="$(<"$PIDFILE")"
  [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null && grep -q qemu "/proc/$pid/comm" 2>/dev/null
}

check_not_running() {
  if is_running; then
    die "la VM tourne déjà (PID $(<"$PIDFILE")). Ferme-la d'abord."
  fi
}

check_disk() {
  [[ -f "$DISK" ]] || die "pas de disque. Lance d'abord : $PROG init --iso <fichier.iso>"
}

# ── Construction de la ligne de commande QEMU ───────────────────────────────
pick_audio() {
  local wanted="$AUDIO" available runtime
  available="$("$QEMU" -audiodev help 2>/dev/null || true)"
  runtime="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
  if [[ "$wanted" == auto ]]; then
    if [[ -S "$runtime/pipewire-0" ]] && grep -qx pipewire <<<"$available"; then
      wanted=pipewire
    elif [[ -S "$runtime/pulse/native" ]] && grep -qx pa <<<"$available"; then
      wanted=pa
    elif grep -qx alsa <<<"$available"; then
      wanted=alsa
    else
      wanted=none
    fi
  fi
  printf '%s' "$wanted"
}

build_args() {
  local cpu="host" audio extra=() pointer_dev cursor
  case "$POINTER" in
    tablet)
      pointer_dev="virtio-tablet-pci"
      cursor="on"
      ;;
    mouse)
      # Souris PS/2 intégrée à la machine q35 : Android la voit comme une
      # vraie souris (la souris virtio est prise pour un stylet).
      pointer_dev=""
      cursor="off"
      ;;
    *) die "POINTER doit valoir « tablet » ou « mouse » (actuellement : $POINTER)" ;;
  esac
  if [[ "$HIDE_HYPERVISOR" == 1 ]]; then
    cpu="host,-hypervisor,kvm=off"
  fi

  QEMU_ARGS=(
    -name "$PROG"
    -pidfile "$PIDFILE"
    -monitor "unix:$(esc "$MONITOR"),server=on,wait=off"
    -enable-kvm
    -machine q35
    -cpu "$cpu"
    -smp "$CPUS"
    -m "$RAM"
    -drive "file=$(esc "$DISK"),if=virtio,format=qcow2"
    -device "virtio-vga-gl,xres=$WIDTH,yres=$HEIGHT"
    -display "$DISPLAY_BACKEND,gl=on,show-cursor=$cursor"
    -device virtio-keyboard-pci
    -device virtio-rng-pci
    -nic "user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:$ADB_PORT-:5555"
  )

  if [[ -n "$pointer_dev" ]]; then
    QEMU_ARGS+=(-device "$pointer_dev")
  fi

  audio="$(pick_audio)"
  if [[ "$audio" != none ]]; then
    QEMU_ARGS+=(
      -audiodev "$audio,id=snd0"
      -device intel-hda
      -device "hda-duplex,audiodev=snd0"
    )
  fi

  if [[ -n "$EXTRA_ARGS" ]]; then
    read -r -a extra <<<"$EXTRA_ARGS"
    QEMU_ARGS+=("${extra[@]}")
  fi
}

# ── Commandes ───────────────────────────────────────────────────────────────
cmd_init() {
  local iso="" size="$DISK_SIZE" force=0
  while (($#)); do
    case "$1" in
      --iso)
        iso="${2:?--iso attend un fichier}"
        shift 2
        ;;
      --size)
        size="${2:?--size attend une taille, ex. 64G}"
        shift 2
        ;;
      --force)
        force=1
        shift
        ;;
      *) die "option inconnue pour init : $1" ;;
    esac
  done

  need "$QEMU_IMG" "fourni par QEMU"
  mkdir -p "$DATA_DIR"

  if [[ -n "$iso" ]]; then
    [[ -f "$iso" ]] || die "ISO introuvable : $iso"
    ln -sfn "$(realpath "$iso")" "$ISO_LINK"
    info "ISO enregistrée : $(realpath "$iso")"
    info "Empreinte SHA-256 (à comparer avec celle publiée sur SourceForge) :"
    sha256sum "$iso"
  elif [[ ! -e "$ISO_LINK" ]]; then
    warn "aucune ISO indiquée. Télécharge BlissOS (version Gapps) ici :"
    warn "  https://sourceforge.net/projects/blissos-x86/files/Official/"
    warn "puis relance : $PROG init --iso <fichier.iso>"
  fi

  if [[ -f "$DISK" && "$force" != 1 ]]; then
    if [[ -n "$iso" ]]; then
      info "Le disque existe déjà, seule l'ISO a été mise à jour."
      return 0
    fi
    die "le disque existe déjà ($DISK). Ajoute --force pour l'effacer et repartir de zéro."
  fi

  check_not_running
  rm -f "$DISK"
  "$QEMU_IMG" create -q -f qcow2 "$DISK" "$size"
  info "Disque créé : $DISK ($size, l'espace n'est occupé qu'au fur et à mesure)"
  info "Étape suivante : $PROG install"
}

cmd_install() {
  check_kvm
  check_disk
  check_not_running
  need "$QEMU" "QEMU"
  [[ -e "$ISO_LINK" ]] || die "pas d'ISO. Lance : $PROG init --iso <fichier.iso>"

  cat <<'EOF'
Installation de BlissOS — résumé (détails dans le README) :
  1. Menu de démarrage : « Installation » (pas Live, Vulkan ni Debug)
  2. Create/Modify partitions → « No » à GPT → type de table « dos »
  3. cfdisk : New → Primary → toute la taille → Bootable → Write (yes) → Quit
  4. Choisir la partition (vda1) → formater en ext4
  5. GRUB : Oui · GRUB EFI : Non · système en lecture/écriture : Oui · OTA : Non
  6. Reboot : la VM redémarre sur le disque (l'ISO n'est utilisée qu'une fois)
EOF

  build_args
  QEMU_ARGS+=(
    -drive "file=$(esc "$ISO_LINK"),media=cdrom,readonly=on"
    -boot once=d
  )
  exec "$QEMU" "${QEMU_ARGS[@]}"
}

cmd_run() {
  local fullscreen="$FULLSCREEN"
  while (($#)); do
    case "$1" in
      -w | --windowed)
        fullscreen=0
        shift
        ;;
      -f | --fullscreen)
        fullscreen=1
        shift
        ;;
      -m | --mouse)
        POINTER=mouse
        shift
        ;;
      -t | --tablet)
        POINTER=tablet
        shift
        ;;
      *) die "option inconnue pour run : $1" ;;
    esac
  done

  check_kvm
  check_disk
  check_not_running
  need "$QEMU" "QEMU"

  build_args
  if [[ "$fullscreen" == 1 ]]; then
    QEMU_ARGS+=(-full-screen)
  fi
  exec "$QEMU" "${QEMU_ARGS[@]}"
}

adb_target() { printf '127.0.0.1:%s' "$ADB_PORT"; }

adb_connect() {
  need adb "fourni par android-tools"
  is_running || die "la VM ne tourne pas. Lance-la d'abord : $PROG"
  adb connect "$(adb_target)" >/dev/null
}

cmd_adb() {
  adb_connect
  exec adb -s "$(adb_target)" "$@"
}

cmd_orientation() {
  local value
  case "${1:-lock}" in
    lock) value=true ;;
    unlock) value=false ;;
    *) die "usage : $PROG orientation [lock|unlock]" ;;
  esac
  adb_connect
  adb -s "$(adb_target)" shell wm set-ignore-orientation-request "$value"
  if [[ "$value" == true ]]; then
    info "Orientation bloquée : les jeux ne font plus pivoter l'écran (réglage conservé par Android)."
  else
    info "Orientation libre : les applis peuvent à nouveau faire pivoter l'écran."
  fi
}

monitor() {
  need socat "fourni par le paquet socat"
  is_running || die "la VM ne tourne pas. Lance-la d'abord : $PROG"
  [[ -S "$MONITOR" ]] || die "moniteur QEMU introuvable ($MONITOR) : relance la VM avec cette version de $PROG."
  printf '%s\n' "$1" | socat -t 1 - "UNIX-CONNECT:$MONITOR" | tr -d '\r'
}

cmd_pointer() {
  local want="${1:-}" mice line index
  mice="$(monitor "info mice")"
  case "$want" in
    mouse | souris) line="$(grep -i 'ps/2' <<<"$mice" | head -n 1)" ;;
    tablet | tablette) line="$(grep -i 'absolute' <<<"$mice" | head -n 1)" ;;
    "")
      grep -i 'mouse #' <<<"$mice"
      return 0
      ;;
    *) die "usage : $PROG pointer [mouse|tablet]" ;;
  esac
  [[ -n "$line" ]] || die "périphérique introuvable dans la VM pour « $want »"
  index="$(grep -o 'Mouse #[0-9]*' <<<"$line" | grep -o '[0-9]*$')"
  monitor "mouse_set $index" >/dev/null
  if [[ "$want" == mouse || "$want" == souris ]]; then
    info "Mode souris : clique dans la fenêtre pour la capturer (Ctrl+Alt+G pour la libérer)."
    info "Le curseur d'Android est caché dans ce mode ; celui de XtMapper reste visible."
  else
    info "Mode tablette : curseur visible, souris libre."
  fi
}

cmd_status() {
  printf 'blissvm %s\n' "$VERSION"
  printf '  configuration : %s%s\n' "$CONFIG_FILE" "$([[ -f "$CONFIG_FILE" ]] || printf ' (absent, réglages par défaut)')"
  printf '  données       : %s\n' "$DATA_DIR"
  if [[ -f "$DISK" ]]; then
    printf '  disque        : %s (%s occupés)\n' "$DISK" "$(du -h "$DISK" | cut -f1)"
  else
    printf '  disque        : aucun\n'
  fi
  if [[ -e "$ISO_LINK" ]]; then
    printf '  ISO           : %s\n' "$(readlink "$ISO_LINK")"
  else
    printf '  ISO           : aucune\n'
  fi
  if is_running; then
    printf '  état          : en marche (PID %s, ADB sur %s)\n' "$(<"$PIDFILE")" "$(adb_target)"
  else
    printf '  état          : arrêtée\n'
  fi
  printf '  réglages      : %s de RAM, %s cœurs, %sx%s, affichage %s, audio %s, pointeur %s\n' \
    "$RAM" "$CPUS" "$WIDTH" "$HEIGHT" "$DISPLAY_BACKEND" "$(pick_audio)" "$POINTER"
}

cmd_config() {
  if [[ ! -f "$CONFIG_FILE" ]]; then
    mkdir -p "$(dirname "$CONFIG_FILE")"
    cat >"$CONFIG_FILE" <<'EOF'
# Configuration de blissvm. Décommente et modifie les lignes voulues.
#RAM="6G"
#CPUS="4"
#WIDTH="1920"
#HEIGHT="1080"
#FULLSCREEN="1"          # 0 = fenêtre au lancement
#DISPLAY_BACKEND="sdl"   # gtk si l'écran reste noir avec sdl
#AUDIO="auto"            # auto, pipewire, pa, alsa ou none
#POINTER="tablet"        # mouse = souris capturée (nécessaire pour XtMapper)
#ADB_PORT="5590"
#HIDE_HYPERVISOR="1"     # 0 = ne pas masquer la VM
#DISK_SIZE="64G"
#EXTRA_ARGS=""           # arguments QEMU en plus
EOF
    info "Fichier créé."
  fi
  printf '%s\n' "$CONFIG_FILE"
}

cmd_remove() {
  [[ "${1:-}" == --yes ]] || die "efface le disque et toutes les données Android. Confirme avec : $PROG remove --yes"
  check_not_running
  rm -f "$DISK" "$ISO_LINK" "$PIDFILE" "$MONITOR"
  info "VM supprimée (le fichier ISO d'origine n'est pas touché)."
}

usage() {
  cat <<EOF
$PROG $VERSION — BlissOS (Android) dans une VM QEMU/KVM accélérée

Usage : $PROG [commande] [options]

Commandes :
  init --iso FICHIER [--size 64G] [--force]
                       Crée le disque et enregistre l'ISO d'installation
  install              Démarre sur l'ISO pour installer BlissOS
  run [-w|-f] [-m|-t]  Lance Android (commande par défaut)
                       -w : en fenêtre · -f : en plein écran
                       -m : souris capturée (XtMapper) · -t : curseur libre
  pointer [mouse|tablet]
                       Bascule la souris pendant que la VM tourne :
                       mouse = souris capturée (XtMapper), tablet = curseur libre
  orientation [lock|unlock]
                       Empêche (ou autorise) les jeux de faire pivoter l'écran
  adb [ARGS…]          ADB connecté à la VM (ex. : $PROG adb install jeu.apk)
  status               Affiche l'état et les chemins
  config               Crée/affiche le fichier de configuration
  remove --yes         Supprime la VM (disque compris)
  help                 Cette aide

Raccourcis dans la fenêtre : Ctrl+Alt+F plein écran · Ctrl+Alt+G libérer la souris
EOF
}

main() {
  local cmd="${1:-run}"
  (($#)) && shift
  case "$cmd" in
    init) cmd_init "$@" ;;
    install) cmd_install "$@" ;;
    run) cmd_run "$@" ;;
    orientation) cmd_orientation "$@" ;;
    pointer | souris) cmd_pointer "$@" ;;
    adb) cmd_adb "$@" ;;
    status) cmd_status ;;
    config) cmd_config ;;
    remove) cmd_remove "$@" ;;
    help | -h | --help) usage ;;
    version | -V | --version) printf '%s %s\n' "$PROG" "$VERSION" ;;
    -w | --windowed | -f | --fullscreen | -m | --mouse | -t | --tablet) cmd_run "$cmd" "$@" ;;
    *)
      usage >&2
      exit 1
      ;;
  esac
}

main "$@"
