#!/usr/bin/env bash
#
# Installs the MacTahoe KDE global theme + icon theme, along with the
# supporting tools needed to get the "macOS on KDE" look:
#   - yay (AUR helper)
#   - kwin-effects-forceblur (AUR, for the Better Blur KWin effect)
#   - kvantum (Qt theming engine)
#   - Glass (AUR fork of forceblur, refraction effect scoped to the panel)
#
# Targets Arch-based distros running KDE Plasma 6. Safe to re-run: every
# step below skips work that's already done instead of failing on it.

set -euo pipefail

# ============================================================================
# Shared helpers
# ============================================================================

# Clone $1 into $2 only if $2 doesn't already exist.
_clone_or_skip() {
    local url="$1" dir="$2"
    if [[ -d "$dir" ]]; then
        echo "    $dir/ already exists, skipping clone."
    else
        git clone "$url" "$dir"
    fi
}

# Install every package in $@ that isn't already present, via yay
# (covers both official-repo and AUR packages with one code path).
# A failed AUR build (upstream source vs. locally installed kwin/etc. version
# mismatches happen) is reported but doesn't abort the whole script — one
# broken optional package shouldn't block everything that comes after it.
_ensure_packages() {
    local missing=()
    for pkg in "$@"; do
        pacman -Qi "$pkg" &>/dev/null || missing+=("$pkg")
    done
    if [[ ${#missing[@]} -eq 0 ]]; then
        echo "    All dependencies already installed."
        return
    fi
    echo "    Installing: ${missing[*]}"
    if ! yay -S --needed --noconfirm "${missing[@]}"; then
        echo "    Warning: failed to install one or more of: ${missing[*]}" >&2
        echo "    Continuing with the rest of the script — see the build output above for why." >&2
    fi
}

# ============================================================================
# Preflight
# ============================================================================

preflight_checks() {
    echo "==> Running preflight checks..."
    if ! command -v pacman >/dev/null 2>&1; then
        echo "Error: pacman not found — this script targets Arch-based distros." >&2
        exit 1
    fi
    if ! command -v kwriteconfig6 >/dev/null 2>&1; then
        echo "Error: kwriteconfig6 not found — this script targets KDE Plasma 6." >&2
        exit 1
    fi
    echo "    OK."
}

# Ask for the sudo password once, then keep the credential cache alive in the
# background for the rest of the run. Doesn't skip or auto-confirm anything
# that actually prompts you (makepkg's PKGBUILD review still stops and asks)
# — it just stops sudo itself from re-asking after its default timeout.
_sudo_keepalive_start() {
    echo "==> Requesting sudo access (you'll only be asked once)..."
    sudo -v
    while true; do
        sudo -n true
        sleep 60
        kill -0 "$$" 2>/dev/null || exit
    done 2>/dev/null &
    _SUDO_KEEPALIVE_PID=$!
    trap '[[ -n "${_SUDO_KEEPALIVE_PID:-}" ]] && kill "$_SUDO_KEEPALIVE_PID" 2>/dev/null' EXIT
}

# ============================================================================
# MacTahoe KDE global theme
# ============================================================================

install_mactahoe_kde_theme() {
    sudo pacman -S --needed git base-devel

    # MacTahoe-kde's own install.sh copies the Dark variant here (confirmed
    # by reading it) — if it's already there, the theme is already installed.
    local marker="$HOME/.local/share/plasma/look-and-feel/com.github.vinceliuice.MacTahoe-Dark"
    if [[ -d "$marker" ]]; then
        echo "==> MacTahoe KDE global theme already installed, skipping."
        return
    fi

    echo "==> Installing MacTahoe KDE global theme..."
    _clone_or_skip https://github.com/vinceliuice/MacTahoe-kde.git MacTahoe-kde
    (
        cd MacTahoe-kde
        chmod +x install.sh
        ./install.sh
    )
}

# ============================================================================
# yay (AUR helper) — needed for kwin-effects-forceblur
# ============================================================================

install_yay() {
    if command -v yay >/dev/null 2>&1; then
        echo "==> yay already installed, skipping."
        return
    fi
    echo "==> Installing yay (AUR helper)..."
    _clone_or_skip https://aur.archlinux.org/yay.git yay
    (
        cd yay
        makepkg -si
    )
}

# ============================================================================
# Blur effect + Kvantum theming engine
# ============================================================================

install_blur_and_kvantum() {
    echo "==> Installing Better Blur + Kvantum..."
    # kwin-effects-forceblur (AUR, "-git") tracks upstream HEAD and can fail
    # to build against whatever kwin version Arch currently ships — its own
    # blur.cpp unconditionally includes wayland/blur.h, which isn't present
    # in every kwin package release. That's an upstream compatibility issue,
    # not fixable from here; _ensure_packages treats it as non-fatal.
    _ensure_packages kwin-effects-forceblur kvantum
}

# ============================================================================
# MacTahoe icon theme
# ============================================================================

install_mactahoe_icon_theme() {
    # MacTahoe-icon-theme's own install.sh copies the base variant here
    # (confirmed by reading it) — if it's already there, skip reinstalling.
    local marker="$HOME/.local/share/icons/MacTahoe"
    if [[ -d "$marker" ]]; then
        echo "==> MacTahoe icon theme already installed, skipping."
        return
    fi

    echo "==> Installing MacTahoe icon theme..."
    _clone_or_skip https://github.com/vinceliuice/MacTahoe-icon-theme.git MacTahoe-icon-theme
    (
        cd MacTahoe-icon-theme
        chmod +x install.sh
        ./install.sh
    )
}

print_post_install_instructions() {
    cat <<'EOF'

To apply the theme:
  System Settings > Colors & Themes > Global Theme > MacTahoe-dark

For the GTK app blur effect, enable the "Better Blur" KWin extension:
  System Settings > Window Management > Desktop Effects > Better Blur (enable it)

  Open Better Blur > Configure:
    - Force blur active
    - Blur all, except matching

  Open Rounded Corners:
    - Window top corner radius: 24
    - Window bottom corner radius: 24
EOF
}

# ============================================================================
# Liquid Glass dock effect (optional)
#
# Installs the "Glass" KWin effect (community fork of kwin-effects-forceblur,
# adds Snell's-law refraction) and scopes it to the Plasma panel only.
# Source: https://github.com/4v3ngR/kwin-effects-glass
# ============================================================================

install_liquid_glass_dock() {
    local repo_url="${LIQUID_GLASS_REPO:-https://github.com/4v3ngR/kwin-effects-glass.git}"
    # RefractionStrength's real slider range is 0-20 (confirmed in
    # src/kcm/blur_config.ui); it's reinterpreted as an IOR delta once
    # PhysicallyBasedRefraction is on. 12 is a clearly visible, macOS-like
    # bend without going cartoonish — tune to taste.
    local refraction_strength="${LIQUID_GLASS_REFRACTION_STRENGTH:-12}"
    local dock_opacity="${LIQUID_GLASS_DOCK_OPACITY:-85}"
    local build_dir
    build_dir="$(mktemp -d /tmp/kwin-glass-build.XXXXXX)"
    trap '[[ -d "$build_dir" ]] && rm -rf "$build_dir"' RETURN

    echo "==> [1/5] Checking system dependencies..."
    _ensure_packages cmake extra-cmake-modules base-devel git qt6-tools kwin

    echo "==> [2/5] Building/installing the Glass KWin effect..."
    _glass_build_effect "$repo_url" "$build_dir"

    echo "==> [3/5] Writing KWin blur/refraction configuration..."
    _glass_configure_kwin "$refraction_strength"

    echo "==> [4/5] Adding window rule for the panel (${dock_opacity}% opacity)..."
    _glass_add_dock_rule "$dock_opacity"

    echo "==> [5/5] Activating the effect..."
    _glass_activate_effect

    echo "Done. If 'Glass' isn't active, enable it under"
    echo "System Settings > Apps & Windows > Desktop Effects."
}

# --- shader build/install ----------------------------------------------------
_glass_build_effect() {
    local repo_url="$1" build_dir="$2"
    local stamp_file="$HOME/.cache/kwin-glass-built-version"
    local kwin_version
    kwin_version="$(pacman -Q kwin 2>/dev/null | awk '{print $2}')"

    # Skip only if we've already built against this exact kwin version AND
    # the plugin is still on disk — a kwin upgrade invalidates the ABI and
    # silently breaks the effect otherwise (documented upstream behavior).
    if [[ -f "$stamp_file" && "$(cat "$stamp_file")" == "$kwin_version" ]] \
        && find /usr/lib* -path '*kwin*effects/plugins/glass*.so' 2>/dev/null | grep -q .; then
        echo "    glass.so already built for kwin $kwin_version, skipping."
        return
    fi

    echo "    Building for kwin $kwin_version..."
    git clone --depth=1 "$repo_url" "$build_dir/src"
    (
        cd "$build_dir/src"
        mkdir build && cd build
        cmake .. -DCMAKE_INSTALL_PREFIX=/usr
        make -j"$(nproc)"
        sudo make install
    )
    mkdir -p "$(dirname "$stamp_file")"
    echo "$kwin_version" > "$stamp_file"
}

# --- kwinrc: disable stock blur, enable Glass + refraction, scope to dock ---
_glass_configure_kwin() {
    local refraction_strength="$1"
    touch "$HOME/.config/kwinrc"

    # Turn off the stock flat blur so it doesn't double up with Glass.
    kwriteconfig6 --file kwinrc --group Plugins --key blurEnabled --type bool false
    # Best-effort static enable; _glass_activate_effect below verifies this for
    # real over D-Bus instead of just trusting the key name.
    kwriteconfig6 --file kwinrc --group Plugins --key glassEnabled --type bool true

    # Config group name is inherited from the forceblur lineage — it's
    # "Effect-blurplus", not "Effect-glass". Confirmed against src/blur.kcfg.
    local group="Effect-blurplus"
    # BlurDocks off + noise at 0 = no gaussian blur or grain on the panels at
    # all. What's left is the refraction pass only, which is the "clear glass
    # that bends what's behind it" look macOS uses, instead of a frosted/
    # translucent panel.
    kwriteconfig6 --file kwinrc --group "$group" --key BlurDocks --type bool false
    kwriteconfig6 --file kwinrc --group "$group" --key DockBlurStrength --type int 1
    kwriteconfig6 --file kwinrc --group "$group" --key DockNoiseStrength --type int 0
    kwriteconfig6 --file kwinrc --group "$group" --key ExcludeDocks --type bool false
    # Snell's-law (IOR-based) refraction — the physically accurate mode,
    # closest to how light actually bends through curved glass.
    kwriteconfig6 --file kwinrc --group "$group" --key PhysicallyBasedRefraction --type bool true
    kwriteconfig6 --file kwinrc --group "$group" --key RefractionStrength --type double "$refraction_strength"
    # Keep the refraction band tight to the edges (real range is 0-20; default
    # ships at the max, 20, which warps the whole panel instead of just its
    # rim) so the center of the dock reads as clear, undistorted glass.
    kwriteconfig6 --file kwinrc --group "$group" --key RefractionEdgeSize --type double 8
    # Rounder falloff (real range 2-22, "Linear" to "Round") for a soft,
    # lens-like curve at the edge instead of a sharp linear bend.
    kwriteconfig6 --file kwinrc --group "$group" --key RefractionNormalPow --type double 12
    # Scope the whole effect to the panel only, rather than every window.
    # Both the top bar and the app dock in MacTahoe-kde's layout templates
    # are native Plasma panels owned by the plasmashell process, so this one
    # class covers both.
    kwriteconfig6 --file kwinrc --group "$group" --key WindowClasses "plasmashell"
    kwriteconfig6 --file kwinrc --group "$group" --key BlurMatching --type bool true
    kwriteconfig6 --file kwinrc --group "$group" --key BlurNonMatching --type bool false
}

# --- kwinrulesrc: 85% opacity rule for the panel (idempotent) ---------------
_glass_add_dock_rule() {
    local opacity="$1"
    local rulesfile="$HOME/.config/kwinrulesrc"
    local marker="Liquid Glass Dock (auto-managed)"
    touch "$rulesfile"

    local group
    group="$(awk -F'[][]' -v m="$marker" '
        /^\[[0-9]+\]$/ { cur = $2 }
        $0 ~ "Description=" m { print cur; exit }
    ' "$rulesfile")"

    if [[ -z "$group" ]]; then
        local count
        count="$(kreadconfig6 --file kwinrulesrc --group General --key count --default 0)"
        group=$((count + 1))
        kwriteconfig6 --file kwinrulesrc --group General --key count --type int "$group"
        echo "    Adding new window rule [$group]"
    else
        echo "    Updating existing window rule [$group]"
    fi

    kwriteconfig6 --file kwinrulesrc --group "$group" --key Description "$marker"
    kwriteconfig6 --file kwinrulesrc --group "$group" --key wmclass "plasmashell"
    kwriteconfig6 --file kwinrulesrc --group "$group" --key wmclasscomplete --type bool false
    kwriteconfig6 --file kwinrulesrc --group "$group" --key wmclassmatch --type int 3   # substring match
    kwriteconfig6 --file kwinrulesrc --group "$group" --key opacityactive --type int "$opacity"
    kwriteconfig6 --file kwinrulesrc --group "$group" --key opacityactiverule --type int 2   # 2 = Force
    kwriteconfig6 --file kwinrulesrc --group "$group" --key opacityinactive --type int "$opacity"
    kwriteconfig6 --file kwinrulesrc --group "$group" --key opacityinactiverule --type int 2
}

# --- runtime activation, verified over D-Bus instead of assumed ------------
# kwinrc's "glassEnabled" key name is an inference from the build target, not
# documented upstream. Rather than trust it blindly, ask KWin's own Effects
# D-Bus interface (org.kde.kwin.Effects.loadEffect) to load the plugin and
# report its real boolean result. Falls back to the "glass_x11" build id for
# X11 sessions if the Wayland id doesn't load.
_glass_activate_effect() {
    local qdbus
    qdbus="$(command -v qdbus6 || command -v qdbus || true)"
    if [[ -z "$qdbus" ]]; then
        echo "    qdbus not found — can't verify activation, check System Settings manually."
        return
    fi

    local id result
    for id in glass glass_x11; do
        result="$("$qdbus" org.kde.KWin /Effects org.kde.kwin.Effects.loadEffect "$id" 2>/dev/null || echo false)"
        if [[ "$result" == "true" ]]; then
            echo "    Confirmed loaded: effect id '$id'."
            return
        fi
    done
    echo "    Warning: KWin didn't confirm the effect loaded under 'glass' or 'glass_x11'."
    echo "    Enable it manually under System Settings > Apps & Windows > Desktop Effects."
}

# ============================================================================
# Main
# ============================================================================

main() {
    preflight_checks
    _sudo_keepalive_start
    install_mactahoe_kde_theme
    install_yay
    install_blur_and_kvantum
    install_mactahoe_icon_theme
    install_liquid_glass_dock
    print_post_install_instructions
}

main
echo""
echo""
echo""
echo"your install is finished"