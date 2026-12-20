# deployMyBox

Personal setup script for my Debian box (Debian 13 "trixie"): i3 desktop, development tools
and the everyday applications I use.

## Usage

1. Install Debian 13 (base system + user `sysop`), boot it and log in.
2. Copy/clone this repository onto the box.
3. Run the script as root:

   ```sh
   sudo bash run.sh 2>&1 | tee deploy.log
   ```

4. Reboot (NVIDIA driver, `docker` group membership). If Ollama was skipped because the
   NVIDIA driver was not active yet, run after the reboot:

   ```sh
   curl -fsSL https://ollama.com/install.sh | sh
   ```

The user name can be changed with `SYSTEM_USER` (`sudo SYSTEM_USER=alice ./run.sh`).

## What it does

- Enables `contrib`, `non-free` and `non-free-firmware` in the Debian repositories and upgrades the system.
- Installs: unattended security upgrades, needrestart, etckeeper, firmware, CPU microcode,
  NetworkManager, SSH, git, zsh (oh-my-zsh + starship), tmux/screen, htop/btop/nvtop.
- Installs Xorg, i3 (with a ready-made config that uses the wallpaper in `bg/`), xterm and
  the NVIDIA driver from Debian.
- Adds third-party apt repositories (each with its own keyring in `/etc/apt/keyrings` and
  a deb822 `.sources` file): Docker, Brave, Opera, Microsoft (VS Code), Sublime Text, DBeaver.
- Installs nvm for the user (`~/.nvm`) with the latest Node.js LTS as default, Chromium,
  Discord, PHP + composer, Docker CE (with the Compose plugin), Postman and Ollama.

## Node.js versions

nvm is loaded from `~/.zshrc`. New shells use the default (latest LTS). To pick a version
for a project, put it in a `.nvmrc` file next to `package.json`:

```sh
echo 22 > .nvmrc      # any version nvm accepts: 22, 22.11.0, lts/iron ...
nvm install           # installs the .nvmrc version if missing
nvm use               # switches this shell to it
```

Useful commands: `nvm ls` (installed versions), `nvm install --lts` (new LTS),
`nvm alias default lts/*` (default), `nvm install 20 && nvm use 20` (temporary version).

To add nvm to an existing system, run the "nvm" block of `run.sh` as the user
(`NVM_VERSION`, installer and `nvm install --lts`).

## Notes

- Third-party keys are never placed in `/etc/apt/trusted.gpg.d`, so a vendor key only
  signs that vendor's packages.
- Flat repositories (Sublime Text, DBeaver) use `Suites: ./` in deb822 format.
- Not installed on purpose: VirtualBox, Skype, RealVNC Viewer, MongoDB Compass, PulseAudio,
  the standalone docker-compose binary, Powerlevel10k.
