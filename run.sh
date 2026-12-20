#!/usr/bin/env bash
#
# My box personal setup
# Do a basic install of Debian 13 "trixie", boot it, and run this script as root:
#   sudo bash run.sh
#
# Third-party repositories get their own keyring in /etc/apt/keyrings and a deb822
# .sources file (Signed-By), so no vendor key is globally trusted by apt.
#

set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
# keep needrestart from interrupting apt runs while this script is running
export NEEDRESTART_SUSPEND=1

SYSTEM_USER="${SYSTEM_USER:-sysop}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

#
# Sanity checks
#
if [ "$(id -u)" != "0" ]; then
  echo "You must run this script as root (sudo bash run.sh)."
  exit 1
fi

. /etc/os-release
VERSION_CODENAME="${VERSION_CODENAME:-}"
if [ "${ID:-}" != "debian" ] || [ "$VERSION_CODENAME" != "trixie" ]; then
  echo "WARNING: this script is written for Debian 13 (trixie); this box reports: ${PRETTY_NAME:-unknown}"
fi

if ! id "$SYSTEM_USER" >/dev/null 2>&1; then
  echo "User '$SYSTEM_USER' does not exist on this system."
  exit 1
fi
USER_HOME="$(getent passwd "$SYSTEM_USER" | cut -d: -f6)"
USER_GROUP="$(id -gn "$SYSTEM_USER")"

#
# Helper: add a third-party apt repository with a scoped key
#   add_repo <name> <key-url> <uri> <suites> [components]
# Flat repositories (no components): use an URI ending with "/" and "Suites: ./"
#
add_repo() {
  local name=$1 key_url=$2 uri=$3 suites=$4 comps=${5:-}
  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL "$key_url" | gpg --dearmor --yes -o "/etc/apt/keyrings/${name}.gpg"
  chmod 0644 "/etc/apt/keyrings/${name}.gpg"
  {
    echo "Types: deb"
    echo "URIs: ${uri}"
    echo "Suites: ${suites}"
    [ -n "$comps" ] && echo "Components: ${comps}"
    echo "Signed-By: /etc/apt/keyrings/${name}.gpg"
  } > "/etc/apt/sources.list.d/${name}.sources"
}

#
# Enable contrib / non-free / non-free-firmware (needed for NVIDIA driver and firmware).
# Debian 12+ keeps the archive definition in deb822 format (.sources); .list is the legacy format.
#
echo "==> Configuring Debian repositories"
shopt -s nullglob
for f in /etc/apt/sources.list.d/*.sources; do
  if grep -Eq '^URIs:.*debian\.org' "$f"; then
    tmp="$(mktemp "${f}.XXXXXX")"
    awk '
      BEGIN { RS = ""; ORS = "\n\n" }
      {
        count = split($0, lines, "\n")
        is_debian = 0
        for (i = 1; i <= count; i++) {
          if (lines[i] ~ /^URIs:/ && lines[i] ~ /debian\.org/) is_debian = 1
        }
        for (i = 1; i <= count; i++) {
          if (is_debian && lines[i] ~ /^Components:/) {
            if (lines[i] !~ /(^|[[:space:]])contrib([[:space:]]|$)/) lines[i] = lines[i] " contrib"
            if (lines[i] !~ /(^|[[:space:]])non-free([[:space:]]|$)/) lines[i] = lines[i] " non-free"
            if (lines[i] !~ /(^|[[:space:]])non-free-firmware([[:space:]]|$)/) lines[i] = lines[i] " non-free-firmware"
          }
        }
        for (i = 1; i <= count; i++) {
          printf "%s%s", lines[i], (i < count ? "\n" : "\n\n")
        }
      }
    ' "$f" > "$tmp"
    chmod --reference="$f" "$tmp"
    mv "$tmp" "$f"
  fi
  sed -i 's/^Types: deb deb-src$/Types: deb/' "$f"
done
shopt -u nullglob
if [ -f /etc/apt/sources.list ]; then
  tmp="$(mktemp /etc/apt/sources.list.XXXXXX)"
  awk '
    $1 == "deb" && $0 ~ /debian\.org/ {
      uri = 0
      for (i = 2; i <= NF; i++) {
        if ($i ~ /^https?:\/\//) {
          uri = i
          break
        }
      }
      if (uri > 0) {
        if ($0 !~ /(^|[[:space:]])contrib([[:space:]]|$)/) $0 = $0 " contrib"
        if ($0 !~ /(^|[[:space:]])non-free([[:space:]]|$)/) $0 = $0 " non-free"
        if ($0 !~ /(^|[[:space:]])non-free-firmware([[:space:]]|$)/) $0 = $0 " non-free-firmware"
      }
    }
    { print }
  ' /etc/apt/sources.list > "$tmp"
  chmod --reference=/etc/apt/sources.list "$tmp"
  mv "$tmp" /etc/apt/sources.list
  sed -i 's/^deb-src/#deb-src/' /etc/apt/sources.list
fi

#
# Upgrade system
#
echo "==> Upgrading system"
apt-get update && apt-get -y dist-upgrade

#
# Install basic packages (ssh, git, shell, terminals, diagnostics)
#
echo "==> Installing basic packages"
apt-get install -y curl wget gnupg ca-certificates \
  git git-lfs screen tmux zsh htop btop nvtop fastfetch inxi \
  net-tools iproute2 pciutils usbutils lm-sensors smartmontools \
  bzip2 zip unzip xz-utils zstd rsync \
  openssh-server openssh-client sshfs \
  cryptsetup systemd-cryptsetup golang-go

#
# System maintenance & security: automatic security updates, /etc history in git,
# firmware and CPU microcode, and wireless tools (the old wireless-tools are deprecated)
#
echo "==> Installing maintenance, firmware and networking packages"
apt-get install -y unattended-upgrades needrestart etckeeper \
  firmware-linux firmware-linux-nonfree intel-microcode amd64-microcode \
  iw lxpolkit
cat > /etc/apt/apt.conf.d/20auto-upgrades <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
EOF

#
# Install and configure sudo (drop-in file instead of editing /etc/sudoers directly)
#
echo "==> Configuring sudo"
apt-get install -y sudo
echo "$SYSTEM_USER ALL=(ALL) NOPASSWD: ALL" > "/etc/sudoers.d/$SYSTEM_USER"
chmod 0440 "/etc/sudoers.d/$SYSTEM_USER"
visudo -cf "/etc/sudoers.d/$SYSTEM_USER"

#
# Install Xorg, i3wm, kernel headers and the NVIDIA driver
# nvidia-driver (Debian non-free) builds its kernel module with DKMS, which requires
# matching kernel headers. With Secure Boot the module must be signed/enrolled first.
#
echo "==> Installing Xorg, i3 and the NVIDIA driver"
apt-get install -y linux-headers-amd64 xorg xinit i3 xterm feh nvidia-driver

#
# Install & configure oh-my-zsh + starship prompt
# starship (from Debian) replaces the theme; powerlevel10k is unmaintained and not packaged.
#
echo "==> Installing oh-my-zsh and starship"
apt-get install -y starship fontconfig
if [ -f "$USER_HOME/.oh-my-zsh/oh-my-zsh.sh" ]; then
  echo "    oh-my-zsh already exists, keeping it."
elif [ -e "$USER_HOME/.oh-my-zsh" ]; then
  echo "oh-my-zsh exists at $USER_HOME/.oh-my-zsh but is incomplete; repair or remove it before rerunning." >&2
  exit 1
else
  curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh -o /tmp/ohmyzsh-install.sh
  sudo -u "$SYSTEM_USER" -H sh /tmp/ohmyzsh-install.sh --unattended
fi
# no oh-my-zsh theme; starship draws the prompt
sudo -u "$SYSTEM_USER" -H sed -i 's/^ZSH_THEME=.*/ZSH_THEME=""/' "$USER_HOME/.zshrc"
if ! grep -Fqx 'eval "$(starship init zsh)"' "$USER_HOME/.zshrc"; then
  printf '\neval "$(starship init zsh)"\n' >> "$USER_HOME/.zshrc"
fi
chown "$SYSTEM_USER:$USER_GROUP" "$USER_HOME/.zshrc"
chsh -s "$(command -v zsh)" "$SYSTEM_USER"

# Nerd Font with the glyphs starship uses (font files only, no Powerlevel10k theme)
install -d -m 0755 /usr/local/share/fonts/MesloLGS-NF
for style in Regular Bold Italic "Bold Italic"; do
  curl -fsSL "https://github.com/romkatv/powerlevel10k-media/raw/master/MesloLGS%20NF%20${style// /%20}.ttf" \
    -o "/usr/local/share/fonts/MesloLGS-NF/MesloLGS NF ${style}.ttf"
done
fc-cache -f >/dev/null

#
# Configure keyboard language
#
echo "==> Configuring keyboard and X resources"
printf -- "XKBMODEL=pc105
XKBLAYOUT=us,gr
XKBVARIANT=
#XKBOPTIONS=grp:ctrls_toggle
XKBOPTIONS=grp:alt_shift_toggle
BACKSPACE=guess
" > /etc/default/keyboard

printf -- "XTerm*faceName: MesloLGS NF
#xterm*faceName: Terminus
xterm*faceSize: 12
xterm*renderFont: true
" > "$USER_HOME/.Xresources"
chown "$SYSTEM_USER:$USER_GROUP" "$USER_HOME/.Xresources"

#
# Configure i3wm: write a complete config (i3-config-wizard needs a running X server)
# An existing config is kept.
#
echo "==> Configuring i3"
WALLPAPER=""
if [ -f "$SCRIPT_DIR/bg/KghiCz3.jpg" ]; then
  WALLPAPER="$USER_HOME/Pictures/wallpaper-debian.jpg"
  install -D -o "$SYSTEM_USER" -g "$USER_GROUP" -m 0644 "$SCRIPT_DIR/bg/KghiCz3.jpg" "$WALLPAPER"
fi

if [ ! -f "$USER_HOME/.config/i3/config" ]; then
  cat > /tmp/i3-config <<'EOF'
# i3 config file (v4) - generated by deployMyBox
# Full reference: https://i3wm.org/docs/userguide.html

set $mod Mod4

# Font for window titles. Will also be used by the bar unless a different font
# is used in the bar {} block below.
font pango:monospace 8

# This config is being used for the configurator
# Use Mouse+$mod to drag floating windows to their wanted position
floating_modifier $mod

# start a terminal
bindsym $mod+Return exec xterm

# kill focused window
bindsym $mod+Shift+q kill

# start dmenu (a program launcher)
bindsym $mod+d exec --no-startup-id dmenu_run
# There also is i3-dmenu-desktop which only displays applications shipping a
# .desktop file. It is a wrapper around dmenu, so you need dmenu installed:
# bindsym $mod+d exec --no-startup-id i3-dmenu-desktop

# change focus
bindsym $mod+j focus left
bindsym $mod+k focus down
bindsym $mod+l focus up
bindsym $mod+semicolon focus right

# alternatively, you can use the cursor keys:
bindsym $mod+Left focus left
bindsym $mod+Down focus down
bindsym $mod+Up focus up
bindsym $mod+Right focus right

# move a focused window
bindsym $mod+Shift+j move left
bindsym $mod+Shift+k move down
bindsym $mod+Shift+l move up
bindsym $mod+Shift+semicolon move right

# alternatively, you can use the cursor keys:
bindsym $mod+Shift+Left move left
bindsym $mod+Shift+Down move down
bindsym $mod+Shift+Up move up
bindsym $mod+Shift+Right move right

# split in horizontal orientation
bindsym $mod+h split h

# split in vertical orientation
bindsym $mod+v split v

# enter fullscreen mode for the focused container
bindsym $mod+f fullscreen toggle

# change container layout (stacked, tabbed, toggle split)
bindsym $mod+s layout stacking
bindsym $mod+w layout tabbed
bindsym $mod+e layout toggle split

# toggle tiling / floating
bindsym $mod+Shift+space floating toggle

# change focus between tiling / floating windows
bindsym $mod+space focus mode_toggle

# focus the parent container
bindsym $mod+a focus parent

# define names for default workspaces for which we configure key bindings later on.
# We use variables to avoid repeating the same names in multiple places.
set $ws1 "1"
set $ws2 "2"
set $ws3 "3"
set $ws4 "4"
set $ws5 "5"
set $ws6 "6"
set $ws7 "7"
set $ws8 "8"
set $ws9 "9"
set $ws10 "10"

# switch to workspace
bindsym $mod+1 workspace $ws1
bindsym $mod+2 workspace $ws2
bindsym $mod+3 workspace $ws3
bindsym $mod+4 workspace $ws4
bindsym $mod+5 workspace $ws5
bindsym $mod+6 workspace $ws6
bindsym $mod+7 workspace $ws7
bindsym $mod+8 workspace $ws8
bindsym $mod+9 workspace $ws9
bindsym $mod+0 workspace $ws10

# move focused container to workspace
bindsym $mod+Shift+1 move container to workspace $ws1
bindsym $mod+Shift+2 move container to workspace $ws2
bindsym $mod+Shift+3 move container to workspace $ws3
bindsym $mod+Shift+4 move container to workspace $ws4
bindsym $mod+Shift+5 move container to workspace $ws5
bindsym $mod+Shift+6 move container to workspace $ws6
bindsym $mod+Shift+7 move container to workspace $ws7
bindsym $mod+Shift+8 move container to workspace $ws8
bindsym $mod+Shift+9 move container to workspace $ws9
bindsym $mod+Shift+0 move container to workspace $ws10

# reload the configuration file
bindsym $mod+Shift+c reload
# restart i3 inplace (preserves your layout/session, can be used to upgrade i3)
bindsym $mod+Shift+r restart
# exit i3 (logs you out of your X session)
bindsym $mod+Shift+e exec "i3-nagbar -t warning -m 'You pressed the exit shortcut. Do you really want to exit i3? This will end your X session.' -B 'Yes, exit i3' 'i3-msg exit'"

# resize window (you can also use the mouse for that)
mode "resize" {
        # These bindings trigger as soon as you enter the resize mode

        # Pressing left will shrink the window's width.
        # Pressing right will grow the window's width.
        # Pressing up will shrink the window's height.
        # Pressing down will grow the window's height.
        bindsym j resize shrink width 10 px or 10 ppt
        bindsym k resize grow height 10 px or 10 ppt
        bindsym l resize shrink height 10 px or 10 ppt
        bindsym semicolon resize grow width 10 px or 10 ppt

        # same bindings, but for the arrow keys
        bindsym Left resize shrink width 10 px or 10 ppt
        bindsym Down resize grow height 10 px or 10 ppt
        bindsym Up resize shrink height 10 px or 10 ppt
        bindsym Right resize grow width 10 px or 10 ppt

        # back to normal: Enter or Escape or $mod+r
        bindsym Return mode "default"
        bindsym Escape mode "default"
        bindsym $mod+r mode "default"
}

bindsym $mod+r mode "resize"

# Start i3bar to display a workspace bar (plus the additional information we find
# useful, not included in the default bar configuration)
bar {
        status_command i3status
}

# Autostart
__WALLPAPER_LINE__
exec --no-startup-id lxpolkit
EOF
  if [ -n "$WALLPAPER" ]; then
    sed -i "s#__WALLPAPER_LINE__#exec --no-startup-id feh --bg-scale $WALLPAPER\n#" /tmp/i3-config
  else
    sed -i 's#__WALLPAPER_LINE__##' /tmp/i3-config
  fi
  install -d -o "$SYSTEM_USER" -g "$USER_GROUP" -m 0755 "$USER_HOME/.config/i3"
  install -o "$SYSTEM_USER" -g "$USER_GROUP" -m 0644 /tmp/i3-config "$USER_HOME/.config/i3/config"
  rm -f /tmp/i3-config
else
  echo "    $USER_HOME/.config/i3/config already exists, keeping it."
fi

#
# Third-party repositories (all keys are scoped to their own repository)
#
echo "==> Adding third-party repositories"
add_repo docker    https://download.docker.com/linux/debian/gpg \
                  https://download.docker.com/linux/debian "$VERSION_CODENAME" stable
add_repo brave     https://brave-browser-apt-release.s3.brave.com/brave-browser-archive-keyring.gpg \
                  https://brave-browser-apt-release.s3.brave.com stable main
add_repo opera     https://deb.opera.com/archive.key \
                  https://deb.opera.com/opera-stable stable non-free
add_repo microsoft https://packages.microsoft.com/keys/microsoft.asc \
                  https://packages.microsoft.com/repos/code stable main
add_repo sublime   https://download.sublimetext.com/sublimehq-pub.gpg \
                  https://download.sublimetext.com/ apt/stable/
add_repo dbeaver   https://dbeaver.io/debs/dbeaver.gpg.key \
                  https://dbeaver.io/debs/dbeaver-ce/ ./                    # flat repository
add_repo github-cli https://cli.github.com/packages/githubcli-archive-keyring.gpg \
                   https://cli.github.com/packages stable main
apt-get update

#
# GitHub CLI
#
echo "==> Installing GitHub CLI"
apt-get install -y gh

#
# Browsers: Chromium (Debian), Brave and Opera (own repositories)
# Opera's package wants to add its own apt source on install; the repository is already
# configured above, so answer "no" in advance.
#
echo "==> Installing browsers"
apt-get install -y chromium brave-browser
echo "opera-stable opera-stable/add-deb-source boolean false" | debconf-set-selections
apt-get install -y opera-stable

#
# Visual Studio Code, Sublime Text, DBeaver
#
echo "==> Installing editors and database tools"
apt-get install -y code sublime-text dbeaver-ce

#
# Discord (no apt repository exists; the client updates itself)
#
echo "==> Installing Discord"
curl -fL 'https://discord.com/api/download?platform=linux&format=deb' -o /tmp/discord.deb
apt-get install -y /tmp/discord.deb

#
# RustDesk remote desktop client (download the Debian package for this machine
# architecture from the latest GitHub release).
#
echo "==> Installing RustDesk"
case "$(dpkg --print-architecture)" in
  amd64) rustdesk_asset_pattern='/rustdesk-[^/]*-x86_64\.deb$' ;;
  arm64) rustdesk_asset_pattern='/rustdesk-[^/]*-aarch64\.deb$' ;;
  *)
    echo "    RustDesk automatic installation is unsupported for architecture $(dpkg --print-architecture)." >&2
    exit 1
    ;;
esac
curl -fsSL https://api.github.com/repos/rustdesk/rustdesk/releases/latest \
  -o /tmp/rustdesk-release.json
rustdesk_url="$(
  grep -oE '"browser_download_url":[[:space:]]*"[^"]+' /tmp/rustdesk-release.json |
    sed 's/^"browser_download_url":[[:space:]]*"//' |
    grep -E "${rustdesk_asset_pattern}" |
    head -n 1
)"
if [ -z "$rustdesk_url" ]; then
  echo "    Could not find a RustDesk package for $(dpkg --print-architecture)." >&2
  exit 1
fi
curl -fL "$rustdesk_url" -o /tmp/rustdesk.deb
apt-get install -y /tmp/rustdesk.deb

#
# Install nvm (Node Version Manager) for the user and make the latest LTS the default
# nvm lives in ~$SYSTEM_USER/.nvm, so every project can use its own Node version via a
# .nvmrc file ("nvm use"); shells without a .nvmrc use the default LTS.
#
echo "==> Installing nvm and the default Node.js LTS"
NVM_VERSION="$(
  curl -fsSL https://api.github.com/repos/nvm-sh/nvm/releases/latest |
    sed -n 's/^[[:space:]]*"tag_name":[[:space:]]*"\\([^"]*\\)".*/\\1/p' |
    head -n 1
)"
if [ -z "$NVM_VERSION" ]; then
  echo "Could not determine the latest nvm release." >&2
  exit 1
fi
curl -fsSL "https://raw.githubusercontent.com/nvm-sh/nvm/${NVM_VERSION}/install.sh" -o /tmp/nvm-install.sh
sudo -u "$SYSTEM_USER" -H env \
  NVM_DIR="$USER_HOME/.nvm" NVM_INSTALL_VERSION="$NVM_VERSION" PROFILE="$USER_HOME/.zshrc" \
  bash /tmp/nvm-install.sh
sudo -u "$SYSTEM_USER" -H bash -c '
  export NVM_DIR="$HOME/.nvm"
  . "$NVM_DIR/nvm.sh"
  nvm install --lts
  nvm alias default "lts/*"
'

#
# Install PHP CLI & composer (both from Debian)
#
echo "==> Installing PHP and composer"
apt-get install -y php-cli php-curl php-zip composer

#
# Install Docker CE (Compose is the docker-compose-plugin, not the standalone binary)
#
echo "==> Installing Docker CE"
apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
usermod -aG docker "$SYSTEM_USER"

#
# Install Postman (no apt repository; tarball release)
#
echo "==> Installing Postman"
curl -fsSL https://dl.pstmn.io/download/latest/linux64 -o /tmp/postman.tar.gz
tar -xzf /tmp/postman.tar.gz -C /opt/
ln -sf /opt/Postman/Postman /usr/local/bin/postman

#
# Install Ollama (https://ollama.com/download/linux)
# The NVIDIA driver from Debian is only active after a reboot. Ollama's installer would
# otherwise try to install NVIDIA's own CUDA driver packages, so only run it when
# nvidia-smi works and shows the GPU (RTX 3060 Ti is supported by Debian's driver).
#
echo "==> Installing Ollama"
if command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi >/dev/null 2>&1; then
  curl -fsSL https://ollama.com/install.sh -o /tmp/ollama_install.sh
  sh /tmp/ollama_install.sh
else
  echo "    NVIDIA driver is not active yet. Reboot and run:"
  echo "      curl -fsSL https://ollama.com/install.sh | sh"
fi

#
# Cleanup
#
rm -f /tmp/ohmyzsh-install.sh /tmp/discord.deb /tmp/rustdesk-release.json /tmp/rustdesk.deb \
  /tmp/nvm-install.sh /tmp/postman.tar.gz /tmp/ollama_install.sh
apt-get -y autoremove
apt-get clean

echo
echo "==> Done. Reboot now (NVIDIA driver, docker group membership)."
[ -f "$USER_HOME/.config/i3/config" ] && echo "    i3: $mod+Enter opens xterm, $mod+d opens dmenu."
echo "    Log in as $SYSTEM_USER and start the desktop with: startx"
