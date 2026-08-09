# macos-kde

A one-shot install script that turns a KDE Plasma 6 desktop into a
macOS-Tahoe-style setup: the [MacTahoe](https://github.com/vinceliuice/MacTahoe-kde)
global theme and [icon theme](https://github.com/vinceliuice/MacTahoe-icon-theme),
plus a top menu bar and app dock with a "Liquid Glass" refraction effect —
tuned for maximum fidelity to real macOS Liquid Glass, clear rather than
frosted, scoped exclusively to the panel/dock.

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

To actually install the theme (`./install.sh` or `./install-gui.sh`), your
**host machine** needs:

- One of: **pacman** (Arch and derivatives), **apt** (Debian, Ubuntu,
  Kubuntu, KDE neon), **dnf** (Fedora), or **zypper** (openSUSE)
- KDE Plasma 6 (`kwriteconfig6` must be on `PATH`)
- An active graphical session — the script reloads KWin and writes to your
  live `~/.config/kwinrc` / `~/.config/kwinrulesrc`

This is not optional and Docker doesn't get you around it — the
[Development sandbox](#development-sandbox-docker) runs Arch *inside the
container* (so your host OS doesn't matter for it), but a container has no
real desktop session to apply anything to. It's for testing the script's
logic in isolation, not an alternative way to actually get the theme
installed without a real KDE session. If your host isn't running one of
Plasma 6 on those four package managers, there isn't currently a way to get
a real install from this repo.

> [!NOTE]
> Only the `pacman` path has actually been run end-to-end (both live and in
> the Docker sandbox). The `apt`/`dnf`/`zypper` paths are built from the
> dependency lists documented by the upstream
> [kwin-effects-forceblur](https://github.com/taj-ny/kwin-effects-forceblur)
> and [kwin-effects-glass](https://github.com/4v3ngR/kwin-effects-glass)
> projects themselves, but haven't been verified on real Debian/Fedora/
> openSUSE hardware. If something breaks on one of those, that's expected
> until someone tests and reports back — see
> [Known issues](#known-issues).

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
popping up a separate terminal app. The sudo password prompt and any
interactive confirmations still happen exactly as they do on the command
line — they just show up in the log panel and an inline input field instead
of a separate window; the input field auto-masks itself when it detects a
password prompt. The Installing screen stays up for at least 30 seconds even
if the real work finishes faster, driven by a real (not fake) progress bar
parsed from install.sh's own step markers, so it doesn't flash by too
quickly to read. A `gui/macos-kde-installer.desktop` file is included if you
want it in your app launcher.

You'll be asked for your `sudo` password once, up front — it's cached in the
background for the rest of the run.

The script is safe to re-run. Every step checks whether it's already done
(package installed, theme already copied, effect already built for the
current `kwin` version, window rule already present) and skips it instead of
redoing the work.

## What it installs

The script detects your package manager once at startup (`pacman` > `apt` >
`dnf` > `zypper`, first match wins) and uses it for everything below.

| Step | On `pacman` | On `apt` / `dnf` / `zypper` |
|---|---|---|
| MacTahoe global theme ([vinceliuice/MacTahoe-kde](https://github.com/vinceliuice/MacTahoe-kde)) | Same everywhere — it's just `cp`/`sed`, no package manager involved | Same as `pacman` |
| kvantum | `kvantum` | `qt6-style-kvantum` (apt) / `kvantum` (dnf) / `kvantum-manager` (zypper) |
| MacTahoe icon theme ([vinceliuice/MacTahoe-icon-theme](https://github.com/vinceliuice/MacTahoe-icon-theme)) | Same everywhere — also just file copies | Same as `pacman` |
| Glass KWin effect ([4v3ngR/kwin-effects-glass](https://github.com/4v3ngR/kwin-effects-glass)) | Built from source, scoped to the top bar + dock only | Same as `pacman`, different dev packages |

`yay` and `kwin-effects-forceblur` ("Better Blur") used to be installed
here too — both are gone now. Glass is a fork of forceblur and shares its
exact kwinrc config group (`Effect-blurplus`), so running both meant
whichever configured last silently clobbered the other's settings; on top
of that, forceblur was separately known to fail to build against several
`kwin` releases. Once forceblur was gone, `yay` had nothing AUR-exclusive
left to install either — kvantum is an official-repo package on every
distro here, and Glass builds straight from GitHub source with plain
`cmake`/`make`, no AUR helper involved. This script doesn't set up general
window/GTK-app blur; Glass is scoped to the dock only, on purpose (see
below).

## Liquid Glass dock effect

The Glass effect is built from source, configured, and activated
automatically, tuned to be as close to real macOS Liquid Glass as the
effect's config surface allows:

- Blur and noise are turned **off** for the panel/dock — only the
  refraction (lens-bend) pass is left, for a clear-glass look rather than
  frosted glass.
- Physically-based (Snell's-law/IOR) refraction mode, with the bevel
  intensity and edge parallax pushed toward the high end of their ranges for
  a pronounced rounded-lens edge and a visible "things shift as they pass
  behind the glass" effect, instead of a flat pane with blurred edges.
  Refraction is a single global setting shared by whatever the effect is
  scoped to — see [Known issues](#known-issues) for what that means if you
  ever widen the scope yourself.
- A faint white base tint (~8% alpha) with auto-adjust enabled, so its
  strength scales with whatever's behind the panel instead of sitting at a
  fixed opacity.
- Edge lighting enabled for the dock specifically, for a subtle specular
  highlight along the glass's edge.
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

The bevel intensity, edge parallax, tint, and edge lighting aren't exposed
as env vars yet — edit `_glass_configure_kwin` in `install.sh` directly if
you want to retune them.

Example:

```bash
LIQUID_GLASS_REFRACTION_STRENGTH=16 ./install.sh
```

## After installing

- **Apply the theme**: System Settings > Colors & Themes > Global Theme > MacTahoe-dark
- **Glass effect**: enabled automatically. If it doesn't show as active,
  enable it manually under System Settings > Apps & Windows > Desktop Effects.

## Repository layout

| Path | What it is |
|---|---|
| `install.sh` | The actual installer. Everything else is a wrapper around this. |
| `install-gui.sh` | Bootstraps PySide6, then launches the GUI wizard. |
| `gui/install_gui.py` | The GUI itself (welcome screen, sliders, embedded-terminal install step). |
| `gui/macos-kde-installer.desktop` | Optional app-launcher entry for the GUI. |
| `Dockerfile` / `.dockerignore` | The development sandbox — see below. |
| `.vscode/launch.json` | `bashdb` debug config for stepping through `install.sh` in VS Code (requires the [Bash Debug](https://marketplace.visualstudio.com/items?itemName=rogalmic.bash-debug) extension). |

## Development sandbox (Docker)

A `Dockerfile` is included for exercising the script's package-install and
build logic in isolation — useful when changing `install.sh` itself, since
running it directly against a real desktop means a broken KWin build can
crash your live session (see [Usage](#usage) above).

The image is Arch-based, so it only exercises the `pacman` code path —
there's no equivalent sandbox here yet for the `apt`/`dnf`/`zypper` paths
(see [Known issues](#known-issues)). `bash -n install.sh` still checks the
whole script's syntax regardless of which branches you can actually run.

**Build the image** (Arch + `base-devel`, with all of `install.sh`'s build
dependencies — `cmake`, `extra-cmake-modules`, `qt6-tools`, `kwin`,
`kconfig` — pre-installed):

```bash
docker build -t macos-kde-sandbox .
```

**Run it interactively** and try the script from inside:

```bash
docker run -it macos-kde-sandbox
./install.sh
```

**Check a single thing without a full run**, e.g. confirming the script still
parses or that a specific tool exists in the image:

```bash
docker run --rm macos-kde-sandbox bash -n install.sh
docker run --rm macos-kde-sandbox bash -c 'command -v kwriteconfig6'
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

- Refraction (bevel intensity, edge parallax, strength) is a single global
  setting in the Glass effect, not scoped per window class. If you ever
  widen `WindowClasses` beyond `plasmashell` yourself, regular windows will
  pick up the same refraction bend as the dock, not just blur — that's a
  real constraint of the upstream effect's config, not a bug in this
  script. At window scale a small edge-pixel bend should read as a subtle
  bevel rather than a distortion, but this hasn't been visually verified.
- If the Glass effect stops working after a system upgrade, re-run
  `./install.sh` — it detects the new `kwin` version (via `kwin_wayland
  --version`/`kwin_x11 --version`, so this works the same way on every
  distro) and rebuilds automatically.
- The `apt`/`dnf`/`zypper` dependency lists ([What it installs](#what-it-installs))
  are copied from `kwin-effects-glass`'s own README, not verified against
  real hardware by this project. If a package name is wrong or missing for
  your distro/release, `_ensure_packages` will report the failure and the
  script continues rather than aborting — check the error output, fix the
  package list for your case, and consider opening an issue or PR with the
  correction.
- `kvantum`'s package name on Debian/Ubuntu (`qt6-style-kvantum`) may not be
  in your distro's default repos on older releases — if `apt` can't find it,
  you may need a PPA (e.g. Papirus) or to build Kvantum from source instead.
- Only Wayland dependency lists are used for `apt`/`dnf`/`zypper`; X11
  sessions on those distros need different `-devel`/`-dev` package names
  (documented in kwin-effects-glass's README) that this script doesn't
  select automatically yet.
- This script doesn't configure blur for general application windows
  (GTK apps, etc.) — see [What it installs](#what-it-installs) for why
  `kwin-effects-forceblur` was dropped instead of kept alongside Glass.
