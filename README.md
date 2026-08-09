# macos-kde

A one-shot install script that turns a KDE Plasma 6 desktop into a
macOS-Tahoe-style setup: the [MacTahoe](https://github.com/vinceliuice/MacTahoe-kde)
global theme and [icon theme](https://github.com/vinceliuice/MacTahoe-icon-theme),
plus a top menu bar and app dock with a clear "Liquid Glass" refraction effect
(no blur/frosting) instead of the stock flat blur.

## Requirements

- Arch Linux or an Arch-based distro (`pacman`)
- KDE Plasma 6 (`kwriteconfig6` must be on `PATH`)
- An active graphical session — the script reloads KWin and writes to your
  live `~/.config/kwinrc` / `~/.config/kwinrulesrc`

To try changes to the script without touching your real desktop, see
[Development sandbox](#development-sandbox) below.

## Usage

```bash
./install.sh
```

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

## Development sandbox

A `Dockerfile` is included for exercising the script's package-install and
build logic in isolation — useful when changing `install.sh` itself, since
running it directly against a real desktop means a broken KWin build can
crash your live session (see [Usage](#usage) above).

```bash
docker build -t macos-kde-sandbox .
docker run -it macos-kde-sandbox
./install.sh
```

**This does not apply the theme or run the Glass effect** — there's no
display server, D-Bus session bus, or `kwin`/`plasmashell` process inside a
container, so those parts have nothing to attach to. It's for catching
packaging/build/config-writing bugs before they reach your actual desktop,
not for previewing the result.

## Known issues

- `kwin-effects-forceblur-git` can fail to build if your installed `kwin`
  package doesn't ship the `wayland/blur.h` header its source expects — an
  upstream compatibility issue between that AUR package's git HEAD and
  certain `kwin` releases, not something this script can fix. The install
  continues without it; you'll just be missing GTK app window blur.
- If the Glass effect stops working after a system upgrade, re-run
  `./install.sh` — it detects the new `kwin` version and rebuilds
  automatically.
