# Bootstrapping on a new Windows machine

## Prerequisites

Enable **Windows Developer Mode** (*Settings → System → For developers → Developer Mode*) so MSYS2 `ln -s` (`MSYS=winsymlinks:nativestrict`) and Scoop can create native NTFS symlinks without elevation.

## 1. Initial PowerShell bootstrap

To solve the "chicken and egg" issue of not yet having `git` to clone this repo, run from Windows PowerShell:

```powershell
Invoke-WebRequest -UseBasicParsing https://raw.githubusercontent.com/wilson/env/master/scripts/windows/bootstrap.ps1 -OutFile $env:TEMP\bootstrap.ps1
powershell -ExecutionPolicy Bypass -File $env:TEMP\bootstrap.ps1 -DryRun
powershell -ExecutionPolicy Bypass -File $env:TEMP\bootstrap.ps1
& "$env:USERPROFILE\scoop\shims\git.exe" clone https://github.com/wilson/env.git "$env:USERPROFILE\.dotfiles"
Remove-Item $env:TEMP\bootstrap.ps1
```

`bootstrap.ps1` idempotently sets unified `HOME` / `XDG_*` / `MSYS` User environment variables, installs Scoop and native Windows tools (`git`, `msys2`, `neovim`, `neovide`, `mise`, `wezterm-nightly`), and installs base MSYS2 UCRT64 packages (`zsh`, `make`, `rsync`, `curl`, `mingw-w64-ucrt-x86_64-gcc`). No Visual Studio / MSVC Build Tools are required — Tree-sitter parsers build cleanly against UCRT64 `gcc`.

## 2. Run `install.sh` from MSYS2 UCRT64 zsh

Launch MSYS2 UCRT64 zsh and run the dotfiles installer:

```powershell
& "$env:USERPROFILE\scoop\apps\msys2\current\msys2_shell.cmd" -ucrt64 -shell zsh
```

Inside the MSYS2 zsh window:

```sh
~/.dotfiles/install.sh
```

This links dotfiles into `~/.config` (and `~/.zshenv`), installs `mise` tools, downloads and registers IBM Plex Mono per-user (via `scripts/windows/install-fonts.ps1`), syncs Neovim plugins and Tree-sitter parsers, and builds zsh completion/precompile caches.

## 3. Launch WezTerm

Open WezTerm from the Start Menu — `wezterm.lua` boots straight into MSYS2 UCRT64 zsh with IBM Plex Mono.

Key bindings that differ from macOS (`Ctrl+Shift` in place of `Cmd`):
- `Ctrl+Shift+C` / `Ctrl+Shift+V` — copy / paste (leaves `Ctrl+C` as `SIGINT`)
- `Ctrl+Shift+T` / `Ctrl+Shift+W` / `Ctrl+Shift+I` / `Ctrl+Shift+K` — new tab / close tab (or `:bd` in nvim) / rename tab / clear scrollback
- `Ctrl+Shift+{` / `Ctrl+Shift+}` — switch tabs left / right
- `Ctrl+Shift+PageUp` / `Ctrl+Shift+PageDown` — move tab left / right

## Ongoing updates

`bootstrap.ps1` is an idempotent bootstrapper (it skips already-installed Scoop apps and MSYS2 packages). To update components later:

```sh
# Scoop native Windows apps (git, msys2, neovim, neovide, mise, wezterm-nightly)
scoop update && scoop update '*'

# MSYS2 UCRT64 packages
pacman -Syu

# Mise tools, Neovim plugins/parsers, and zsh caches
~/.dotfiles/install.sh
```
