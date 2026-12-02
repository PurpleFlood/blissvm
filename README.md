# blissvm

Faire tourner **BlissOS** (Android pour PC) dans une machine virtuelle QEMU/KVM
**fluide**, avec le rendu 3D fait par la carte graphique, pour jouer à des jeux
Android (Clash Royale, Clash of Clans…) sur Linux.

```
blissvm init --iso Bliss-v16.9.7-x86_64-OFFICIAL-gapps-20241011.iso
blissvm install
blissvm
```

## Pourquoi pas virt-manager ou Waydroid ?

- **Waydroid** a besoin de Mesa (AMD/Intel). Avec une carte **NVIDIA**, il
  retombe sur un rendu logiciel par le processeur : lent et gourmand.
- **virt-manager/libvirt + Spice OpenGL** donne un écran noir ou un affichage
  très lent avec le pilote NVIDIA (partage d'image dmabuf, liste de
  périphériques de libvirt).
- **blissvm** lance QEMU directement avec un affichage SDL (ou GTK) en
  OpenGL : la VM dessine avec `virtio-gpu` + virgl, et l'image s'affiche dans la
  même fenêtre sans être recopiée. Ça marche avec NVIDIA, AMD et Intel.

Autres réglages inclus :

- souris « tablette » (mouvement identique à l'hôte, pas de capture) avec le
  curseur de l'hôte affiché (`show-cursor=on`) ;
- résolution fixe (1920x1080 par défaut) et plein écran ;
- VM masquée aux applis (`-cpu host,-hypervisor,kvm=off`) : sans ça, certains
  jeux (dont Clash Royale) se ferment au lancement ;
- ADB redirigé sur `127.0.0.1:5590` (pas exposé au réseau) ;
- son PipeWire, PulseAudio ou ALSA détecté automatiquement.

## Prérequis

- Linux **x86_64** avec la virtualisation activée dans le BIOS (Intel VT-x ou
  AMD-V) et l'accès à `/dev/kvm` (groupe `kvm`).
- Un pilote graphique avec OpenGL (NVIDIA propriétaire, Mesa pour AMD/Intel).
- L'ISO de BlissOS **Gapps** (avec le Play Store), à télécharger dans
  `Official → BlissOS16` sur
  [SourceForge](https://sourceforge.net/projects/blissos-x86/files/Official/).
  Version testée : `Bliss-v16.9.7-x86_64-OFFICIAL-gapps-20241011.iso`
  (Android 13). Ne la télécharge que sur SourceForge ou blissos.org.

## Installation

### NixOS (flake)

Dans `flake.nix` :

```nix
inputs.blissvm = {
  url = "github:PurpleFlood/blissvm";
  inputs.nixpkgs.follows = "nixpkgs";
};
```

Puis ajoute le module à ta configuration et active-le :

```nix
imports = [ inputs.blissvm.nixosModules.default ];
programs.blissvm.enable = true;
```

Une entrée « BlissOS » apparaît aussi dans le lanceur d'applications.

### Avec Nix, sans NixOS

```sh
nix run github:PurpleFlood/blissvm -- help
# ou pour l'installer dans ton profil :
nix profile install github:PurpleFlood/blissvm
```

> Sur une distribution autre que NixOS, un QEMU compilé par Nix ne trouve pas
> toujours le pilote OpenGL du système. Si l'écran reste noir ou que QEMU se
> plaint d'EGL/OpenGL, utilise [nixGL](https://github.com/nix-community/nixGL)
> (`nixGL blissvm`) ou bien le QEMU de ta distribution avec le script seul
> (ci-dessous).

### Sans Nix (Gentoo, Arch, Debian…)

Le script ne dépend que de QEMU (avec SDL ou GTK, OpenGL et virglrenderer) et,
pour les commandes ADB, d'`android-tools`.

```sh
install -Dm755 blissvm.sh ~/.local/bin/blissvm
install -Dm644 blissvm.desktop ~/.local/share/applications/blissvm.desktop
```

Gentoo : `app-emulation/qemu` avec les USE `sdl opengl virgl` (et `pipewire`
ou `pulseaudio`), plus `dev-util/android-tools`.

## Utilisation

### 1. Créer la VM

```sh
blissvm init --iso ~/Téléchargements/Bliss-v16.9.7-x86_64-OFFICIAL-gapps-20241011.iso
```

Ça crée un disque de 64 Go (`--size` pour changer) dans
`~/.local/share/blissvm/`. Il n'occupe que la place réellement utilisée.
L'empreinte SHA-256 de l'ISO s'affiche : compare-la avec celle de SourceForge.

### 2. Installer BlissOS

```sh
blissvm install
```

1. Dans le menu de démarrage, choisis **Installation**. Évite *Live*,
   *Vulkan* et *Debug*.
2. **Create/Modify partitions**, réponds **No** à GPT, puis choisis le type de
   table **dos**.
3. Dans cfdisk : `New` → `Primary` → toute la taille → **`Bootable`** →
   `Write` (tape `yes`) → `Quit`.
4. Choisis la partition `vda1` et formate-la en **ext4**.
5. Installe **GRUB** : oui. GRUB EFI : non. Système en lecture/écriture : oui.
   Préparation pour les mises à jour **OTA** : non.
6. **Reboot** : la VM redémarre sur le disque (l'ISO ne sert qu'au premier
   démarrage).

Au menu GRUB du disque, prends la première entrée (*BlissOS … par défaut*).
Les entrées *FFmpeg* (codecs vidéo) et *PC mode* (interface bureau) ne sont pas
utiles pour jouer.

### 3. Lancer Android

```sh
blissvm          # plein écran
blissvm -w       # en fenêtre
```

| Raccourci | Effet |
|---|---|
| Ctrl+Alt+F | Basculer plein écran / fenêtre |
| Ctrl+Alt+G | Libérer la souris (si elle est capturée) |

### 4. Premiers réglages dans Android

- **Clavier AZERTY** : Paramètres → Système → Langues et saisie → Clavier
  physique → *QEMU Virtio Keyboard* → Configurer les dispositions → Français.
- **Play Store** : connecte-toi avec ton compte Google.
- **ADB** (pour la commande `orientation` et `blissvm adb`) : Paramètres → À
  propos → appuie 7 fois sur *Numéro de build* → Options pour les développeurs
  → active le *Débogage USB*. Accepte la demande d'autorisation au premier
  `blissvm adb`.
- **Orientation** : pour que les jeux ne fassent plus pivoter l'écran (ils
  s'affichent alors avec des bandes sur les côtés) :

  ```sh
  blissvm orientation lock
  ```

  Le réglage est conservé par Android, une seule fois suffit.

- **Traduction ARM** (pour les jeux compilés seulement pour ARM) : elle est
  active d'origine sur BlissOS 16. Pour vérifier :
  `blissvm adb shell getprop ro.dalvik.vm.native.bridge` doit répondre
  `libndk_translation.so` ou `libhoudini.so`.

### 5. Jouer au clavier et à la souris (XtMapper)

BlissOS inclut [XtMapper](https://github.com/Xtr126/XtMapper), qui transforme
touches et clics en gestes tactiles (joystick ZQSD, boutons, zoom à deux
doigts…).

- XtMapper lit une **vraie souris** (mouvements relatifs), alors que le mode
  normal utilise une « tablette » (positions absolues, curseur visible). On
  bascule pendant que la VM tourne :

  ```sh
  blissvm pointer mouse    # pour jouer avec XtMapper (souris capturée)
  blissvm pointer tablet   # retour au curseur libre et visible
  ```

  En mode souris, le curseur d'Android est caché (QEMU masque le curseur
  pendant la capture) ; celui de XtMapper, dessiné dans l'image, reste visible.
  Démarre donc en mode normal, lance XtMapper, puis passe en mode souris.
  Ctrl+Alt+G libère la souris.
- Sans root, il s'active par ADB. Ouvre XtMapper une fois, puis laisse tourner
  dans un terminal :

  ```sh
  blissvm adb shell sh /sdcard/Android/data/xtr.keymapper/files/xtMapper.sh
  ```

  Si ce fichier n'existe pas, installe la dernière version de XtMapper :
  `blissvm adb install -r XtMapper-<version>.apk`.
- N'active pas le root dans BlissOS : certains jeux (Supercell) refusent alors
  de se lancer.

## Configuration

```sh
blissvm config   # crée le fichier commenté et affiche son chemin
```

Fichier `~/.config/blissvm/config` :

| Variable | Défaut | Rôle |
|---|---|---|
| `RAM` | `6G` | Mémoire de la VM |
| `CPUS` | `4` | Nombre de cœurs |
| `WIDTH` / `HEIGHT` | `1920` / `1080` | Résolution d'Android |
| `FULLSCREEN` | `1` | Plein écran au lancement |
| `DISPLAY_BACKEND` | `sdl` | `sdl` ou `gtk` |
| `AUDIO` | `auto` | `auto`, `pipewire`, `pa`, `alsa`, `none` |
| `POINTER` | `tablet` | `tablet` (curseur libre) ou `mouse` (souris capturée, pour XtMapper) |
| `ADB_PORT` | `5590` | Port ADB sur l'hôte |
| `HIDE_HYPERVISOR` | `1` | Masquer la VM aux applis |
| `DISK_SIZE` | `64G` | Taille du disque à la création |
| `EXTRA_ARGS` | vide | Arguments QEMU en plus |

Variables d'environnement : `BLISSVM_DATA_DIR`, `BLISSVM_CONFIG`,
`BLISSVM_QEMU` (binaire QEMU à utiliser), `BLISSVM_QEMU_IMG`.

## Toutes les commandes

```
blissvm init --iso FICHIER [--size 64G] [--force]
blissvm install
blissvm [run] [-w|-f] [-m|-t]
blissvm pointer [mouse|tablet]
blissvm orientation [lock|unlock]
blissvm adb [ARGS…]
blissvm status
blissvm config
blissvm remove --yes
```

## Dépannage

- **Écran noir au lancement** : mets `DISPLAY_BACKEND="gtk"` dans la
  configuration. Hors NixOS avec le QEMU de Nix, voir la remarque sur nixGL.
- **« Failed to get "write" lock »** : la VM tourne déjà (dans une autre
  fenêtre ou dans virt-manager). Ferme-la.
- **Pas de curseur** : il s'agit du curseur de l'hôte ; si tu as mis une souris
  relative dans `EXTRA_ARGS`, libère-la avec Ctrl+Alt+G.
- **Un jeu se ferme dès le lancement** : vérifie que `HIDE_HYPERVISOR="1"`.
  Les erreurs se lisent avec
  `blissvm adb logcat -d | grep -E 'FATAL|AndroidRuntime'`.
- **Lenteurs** : baisse la résolution (`WIDTH="1280"`, `HEIGHT="720"`).

## Avertissement

Masquer l'hyperviseur sert à contourner la détection de machine virtuelle de
certaines applis. Supercell tolère les émulateurs, mais d'autres éditeurs
peuvent l'interdire dans leurs conditions d'utilisation : à toi de voir pour
chaque jeu. Les jeux avec un anti-triche noyau (Valorant, etc.) ne sont de
toute façon pas concernés : ce sont des jeux PC.

BlissOS n'est pas fourni par ce projet : blissvm se contente de lancer l'ISO
officielle que tu télécharges toi-même.

## Licence

MIT
