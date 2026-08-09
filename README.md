# macos-kde

A one-shot install script that turns a KDE Plasma 6 desktop into a
macOS-Tahoe-style setup: the [MacTahoe](https://github.com/vinceliuice/MacTahoe-kde)
global theme and [icon theme](https://github.com/vinceliuice/MacTahoe-icon-theme),
plus a top menu bar and app dock with a clear "Liquid Glass" refraction effect
(no blur/frosting) instead of the stock flat blur.

## Contents

- [Requirements](#requirements)
- [Getting started](#getting-started)
- [Usage](#usage)
- [What it installs](#what-it-installs)
- [Liquid Glass dock effect](#liquid-glass-dock-effect)
- [After installing](#after-installing)
- [Repository layout](#repository-layout)
- [Development sandbox (Docker)](#development-sandbox-docker)
- [Known issues](#known-issues)

## Requirements

- Arch Linux or an Arch-based distro (`pacman`)
- KDE Plasma 6 (`kwriteconfig6` must be on `PATH`)
- An active graphical session — the script reloads KWin and writes to your
  live `~/.config/kwinrc` / `~/.config/kwinrulesrc`

To try changes to the script without touching your real desktop, see
[Development sandbox](#development-sandbox-docker) below.

## Getting started

Clone the repo and make the scripts executable (they usually already are,
but `git` doesn't always preserve that bit depending on how you got the
files):

```bash
git clone https://github.com/404-not-found129/macos-kde.git macos-kde
cd macos-kde
chmod +x install.sh install-gui.sh
```

Then pick one of three ways to actually install, in order of how much
hand-holding you want:

1. **`./install.sh`** — the real thing, run directly. Fastest, no extra
   dependencies. See [Usage](#usage).
2. **`./install-gui.sh`** *(beta)* — a graphical wizard on top of the same
   script. Installs [PySide6](https://pypi.org/project/PySide6/) the first
   time you run it. See [Usage](#usage).
3. **Docker sandbox** — build-tests the script's logic without touching your
   real desktop at all. Useful for reviewing changes before running them for
   real, not for actually installing the theme. See
   [Development sandbox](#development-sandbox-docker).

## Usage

```bash
./install.sh
```

Or, for a macOS-Installer-style wizard instead of the raw terminal script:

```bash
./install-gui.sh
```

**This is in beta** — it's had visual/rendering checks and an automated
success/failure test pass on one machine, but not broad testing across
window managers or PySide6 versions. If something looks wrong or breaks,
`./install.sh` is the reliable fallback; it does exactly the same work.

This installs [PySide6](https://pypi.org/project/PySide6/) on first run if
it's missing, then opens a GUI: a welcome screen, sliders for refraction
strength and dock opacity, and an "Install" step. It doesn't reimplement
anything — clicking Install runs `install.sh` with your chosen options in a
real pseudo-terminal (pty) embedded directly in the window, rather than
popping up a separate terminal app. The sudo password prompt and AUR
PKGBUILD review still happen exactly as they do on the command line — they
just show up in the log panel and an inline input field instead of a
separate window; the input field auto-masks itself when it detects a
password prompt. The Installing screen stays up for at least 30 seconds
even if the real work finishes faster, driven by a real (not fake)
progress bar parsed from install.sh's own step markers, so it doesn't flash
by too quickly to read. A `gui/macos-kde-installer.desktop` file is included
if you want it in your app launcher.

You'll be asked for your `sudo` password once, up front — it's cached in the
background for the rest of the run. `makepkg` will still stop and ask you to
review PKGBUILDs / diffs when building AUR packages; that prompt is
intentionally left in place.

The script is safe to re-run. Every step checks whether it's already done
(package installed, theme already copied, effect already built for the
current `kwin` version, window rule already present) and skips it instead of
redoing the work.

## What it installs

| Step | Source | Notes |
|---|---|---|
| MacTahoe global theme | [vinceliuice/MacTahoe-kde](https://github.com/vinceliuice/MacTahoe-kde) | Colors, Plasma theme, panel/dock layout templates |
| yay | [AUR](https://aur.archlinux.org/packages/yay) | Only if not already installed |
| kwin-effects-forceblur | AUR (`-git`) | "Better Blur" — GTK app window blur. **Currently known to fail to build** on some `kwin` versions (see below); this is non-fatal, the rest of the script continues |
| kvantum | official repos | Qt theming engine |
| MacTahoe icon theme | [vinceliuice/MacTahoe-icon-theme](https://github.com/vinceliuice/MacTahoe-icon-theme) | |
| Glass KWin effect | [4v3ngR/kwin-effects-glass](https://github.com/4v3ngR/kwin-effects-glass) | Built from source, scoped to the top bar + dock only |

## Liquid Glass dock effect

The Glass effect is built from source, configured, and activated automatically:

- Blur and noise are turned **off** for the panel/dock — only the refraction
  (lens-bend) pass is left, for a clear-glass look rather than frosted glass.
- Scoped to `plasmashell` only, so it doesn't apply to regular windows.
- A window rule sets the panel to 85% opacity.
- Activation is verified for real over KWin's D-Bus `Effects` interface
  rather than just assumed from a config key.

Tunable via environment variables before running the script:

```bash
LIQUID_GLASS_REFRACTION_STRENGTH=12   # 0-20, how strongly the background bends
LIQUID_GLASS_DOCK_OPACITY=85          # 0-100, panel opacity
LIQUID_GLASS_REPO=https://github.com/4v3ngR/kwin-effects-glass.git
```

Example:

```bash
LIQUID_GLASS_REFRACTION_STRENGTH=16 ./install.sh
```

## After installing

- **Apply the theme**: System Settings > Colors & Themes > Global Theme > MacTahoe-dark
- **GTK app blur** (if `kwin-effects-forceblur` built successfully): enable
  "Better Blur" under System Settings > Window Management > Desktop Effects,
  then configure force-blur and rounded corners (24px top/bottom) there.
- **Glass effect**: enabled automatically. If it doesn't show as active,
  enable it manually under System Settings > Apps & Windows > Desktop Effects.

## Repository layout

| Path | What it is |
|---|---|
| `install.sh` | The actual installer. Everything else is a wrapper around this. |
| `install-gui.sh` | Bootstraps PySide6, then launches the GUI wizard. |
| `gui/install_gui.py` | The GUI itself (welcome screen, sliders, install step). |
| `gui/macos-kde-installer.desktop` | Optional app-launcher entry for the GUI. |
| `Dockerfile` / `.dockerignore` | The development sandbox — see below. |
| `.vscode/launch.json` | `bashdb` debug config for stepping through `install.sh` in VS Code (requires the [Bash Debug](https://marketplace.visualstudio.com/items?itemName=rogalmic.bash-debug) extension). |

## Development sandbox (Docker)

A `Dockerfile` is included for exercising the script's package-install and
build logic in isolation — useful when changing `install.sh` itself, since
running it directly against a real desktop means a broken KWin build can
crash your live session (see [Usage](#usage) above).

**Build the image** (Arch + `base-devel`, with `yay` and all of
`install.sh`'s build dependencies — `cmake`, `extra-cmake-modules`,
`qt6-tools`, `kwin`, `kconfig` — pre-installed):

```bash
docker build -t macos-kde-sandbox .
```

**Run it interactively** and try the script from inside:

```bash
docker run -it macos-kde-sandbox
./install.sh
```

Because `yay` is already built into the image, a run starts from the same
"already installed, skip" state a real second run on a host would — so it
mainly exercises the `kwin-effects-forceblur` and Glass-effect build steps,
which are the parts most likely to break on a dependency change.

**Check a single thing without a full run**, e.g. confirming the script still
parses or that a specific tool exists in the image:

```bash
docker run --rm macos-kde-sandbox bash -n install.sh
docker run --rm macos-kde-sandbox bash -c 'command -v kwriteconfig6 && command -v yay'
```

**Rebuild after changing the Dockerfile itself** (e.g. adding a new
dependency) with `--no-cache` if you need to force a fresh `pacman` sync
rather than reusing cached layers:

```bash
docker build --no-cache -t macos-kde-sandbox .
```

**This does not apply the theme or run the Glass effect** — there's no
display server, D-Bus session bus, or `kwin`/`plasmashell` process inside a
container, so those parts have nothing to attach to. It's for catching
packaging/build/config-writing bugs before they reach your actual desktop,
not for previewing the result. The GUI (`install-gui.sh`) also won't run
here for the same reason — no display server to show a window on.

## Known issues

- `kwin-effects-forceblur-git` can fail to build if your installed `kwin`
  package doesn't ship the `wayland/blur.h` header its source expects — an
  upstream compatibility issue between that AUR package's git HEAD and
  certain `kwin` releases, not something this script can fix. The install
  continues without it; you'll just be missing GTK app window blur.
- If the Glass effect stops working after a system upgrade, re-run
  `./install.sh` — it detects the new `kwin` version and rebuilds
  automatically.
