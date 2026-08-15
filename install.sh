#!/usr/bin/env bash
#
# Installs the MacTahoe KDE global theme + icon theme, along with the
# supporting tools needed to get the "macOS on KDE" look:
#   - kvantum (Qt theming engine)
#   - Glass (fork of kwin-effects-forceblur, tuned for maximum fidelity to
#     real macOS Liquid Glass, scoped exclusively to the panel/dock)
#
# Targets KDE Plasma 6 on Arch (pacman), Debian/Ubuntu/KDE-neon (apt),
# Fedora (dnf), or openSUSE (zypper). Only the pacman path has actually been
# run end-to-end by the people maintaining this script — the others are
# built from each project's own documented dependency lists but haven't been
# verified on real hardware. See README's Known Issues.
#
# Safe to re-run: every step below skips work that's already done instead of
# failing on it.

set -euo pipefail

# Total numbered installation phases (excludes preflight/sudo-request, which
# are quick gates rather than install work). The GUI wizard parses these
# "==> [n/N] ..." lines to drive a real, accurate progress bar instead of a
# fake time-based animation — keep this in sync with the _step calls below.
TOTAL_STEPS=8
_step() {
    echo "==> [$1/$TOTAL_STEPS] $2"
}

# ============================================================================
# Package manager abstraction
# ============================================================================

PKG_MANAGER=""

detect_pkg_manager() {
    if command -v pacman >/dev/null 2>&1; then
        PKG_MANAGER=pacman
    elif command -v apt-get >/dev/null 2>&1; then
        PKG_MANAGER=apt
        echo "    Refreshing apt package lists..."
        sudo apt-get update -qq
    elif command -v dnf >/dev/null 2>&1; then
        PKG_MANAGER=dnf
    elif command -v zypper >/dev/null 2>&1; then
        PKG_MANAGER=zypper
    else
        echo "Error: no supported package manager found (pacman, apt, dnf, zypper)." >&2
        exit 1
    fi
    echo "    Detected package manager: $PKG_MANAGER"
}

_pkg_installed() {
    local pkg="$1"
    case "$PKG_MANAGER" in
        pacman) pacman -Qi "$pkg" &>/dev/null ;;
        apt)    dpkg -s "$pkg" &>/dev/null 2>&1 ;;
        # zypper's build-dep lists include "cmake(Foo)"-style virtual
        # capabilities that rpm -q can't check by name — those always read
        # as "not installed" here, which just means zypper re-verifies them
        # on every run instead of us skipping them. zypper itself is
        # idempotent, so this only costs a little time, not correctness.
        dnf|zypper) rpm -q "$pkg" &>/dev/null 2>&1 ;;
    esac
}

_pkg_install() {
    case "$PKG_MANAGER" in
        pacman) sudo pacman -S --needed --noconfirm "$@" ;;
        apt)    sudo apt-get install -y "$@" ;;
        dnf)    sudo dnf install -y "$@" ;;
        zypper) sudo zypper --non-interactive install "$@" ;;
    esac
}

# The kwin binary reports its own version regardless of which package
# manager or distro installed it — far more portable than trying to guess
# the right "kwin" package name to query on each package manager.
_kwin_version() {
    if command -v kwin_wayland >/dev/null 2>&1; then
        kwin_wayland --version 2>/dev/null | awk '{print $2}'
    elif command -v kwin_x11 >/dev/null 2>&1; then
        kwin_x11 --version 2>/dev/null | awk '{print $2}'
    fi
}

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

# Install every package in $@ that isn't already present.
# A failed build (upstream source vs. locally installed kwin/etc. version
# mismatches happen) is reported but doesn't abort the whole script — one
# broken optional package shouldn't block everything that comes after it.
_ensure_packages() {
    local missing=()
    for pkg in "$@"; do
        _pkg_installed "$pkg" || missing+=("$pkg")
    done
    if [[ ${#missing[@]} -eq 0 ]]; then
        echo "    All dependencies already installed."
        return
    fi
    echo "    Installing: ${missing[*]}"
    if ! _pkg_install "${missing[@]}"; then
        echo "    Warning: failed to install one or more of: ${missing[*]}" >&2
        echo "    Continuing with the rest of the script — see the build output above for why." >&2
    fi
}

# Run a vendored (third-party) install.sh inside directory $1 without letting
# its failure kill the rest of our own script. These are outside our control
# and can trip on environment-specific things we don't depend on ourselves —
# e.g. MacTahoe-icon-theme's installer calls gtk-update-icon-cache, which
# isn't present on every system and isn't required for the icon files
# themselves to be installed correctly. The Glass effect (the actual point
# of this script) shouldn't be blocked by a cosmetic step in someone else's
# installer failing.
_run_vendor_installer() {
    local dir="$1"
    if ! ( cd "$dir" && chmod +x install.sh && ./install.sh ); then
        echo "    Warning: $dir/install.sh exited with an error." >&2
        echo "    Continuing with the rest of the script — see the output above for why." >&2
    fi
}

# Clone, build, and install a KWin effect plugin from source. Only Glass
# uses this now, on every distro — kept general in case another plugin
# needs the same build pattern later.
_build_kwin_plugin() {
    local repo_url="$1" name="$2" plugin_glob="$3"
    local stamp_file="$HOME/.cache/kwin-${name}-built-version"
    local kwin_version
    kwin_version="$(_kwin_version)"

    # Skip only if we've already built against this exact kwin version AND
    # the plugin is still on disk — a kwin upgrade invalidates the ABI and
    # silently breaks the effect otherwise (documented upstream behavior).
    if [[ -n "$kwin_version" && -f "$stamp_file" && "$(cat "$stamp_file")" == "$kwin_version" ]] \
        && find /usr/lib* -path "*kwin*effects/plugins/${plugin_glob}" 2>/dev/null | grep -q .; then
        echo "    $name already built for kwin $kwin_version, skipping."
        return
    fi

    echo "    Building $name for kwin ${kwin_version:-unknown}..."
    local build_dir
    build_dir="$(mktemp -d "/tmp/kwin-${name}-build.XXXXXX")"
    trap '[[ -d "'"$build_dir"'" ]] && rm -rf "'"$build_dir"'"' RETURN

    git clone --depth=1 "$repo_url" "$build_dir/src"
    (
        cd "$build_dir/src"
        mkdir build && cd build
        cmake .. -DCMAKE_INSTALL_PREFIX=/usr
        make -j"$(nproc)"
        sudo make install
    )
    mkdir -p "$(dirname "$stamp_file")"
    [[ -n "$kwin_version" ]] && echo "$kwin_version" > "$stamp_file"
}

# ============================================================================
# Preflight
# ============================================================================

preflight_checks() {
    echo "==> Running preflight checks..."
    detect_pkg_manager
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
    _ensure_packages git

    # MacTahoe-kde's own install.sh copies the Dark variant here (confirmed
    # by reading it) — if it's already there, the theme is already installed.
    local marker="$HOME/.local/share/plasma/look-and-feel/com.github.vinceliuice.MacTahoe-Dark"
    if [[ -d "$marker" ]]; then
        _step 1 "MacTahoe KDE global theme already installed, skipping."
        return
    fi

    _step 1 "Installing MacTahoe KDE global theme..."
    _clone_or_skip https://github.com/vinceliuice/MacTahoe-kde.git MacTahoe-kde
    _run_vendor_installer MacTahoe-kde
}

# ============================================================================
# KWin effect build dependencies
# ============================================================================

install_kwin_build_deps() {
    _step 2 "Installing KWin effect build dependencies..."
    case "$PKG_MANAGER" in
        pacman)
            _ensure_packages cmake extra-cmake-modules qt6-tools kwin
            ;;
        apt)
            # Source: taj-ny/kwin-effects-forceblur + 4v3ngR/kwin-effects-glass
            # READMEs, Debian/Kubuntu/Neon Wayland dependency lists.
            _ensure_packages cmake g++ extra-cmake-modules qt6-tools-dev \
                kwin-dev libkf6configwidgets-dev gettext libkf6crash-dev \
                libkf6globalaccel-dev libkf6kio-dev libkf6service-dev \
                libkf6notifications-dev libkf6kcmutils-dev libkdecorations3-dev \
                libxcb-composite0-dev libxcb-randr0-dev libxcb-shm0-dev \
                vulkan-headers
            ;;
        dnf)
            # Source: same upstream READMEs, Fedora 41/42 Wayland dependency lists.
            _ensure_packages cmake extra-cmake-modules gcc-c++ \
                kf6-kwindowsystem-devel plasma-workspace-devel libplasma-devel \
                qt6-qtbase-private-devel qt6-qtbase-devel kwin-devel \
                kf6-knotifications-devel kf6-kio-devel kf6-kcrash-devel \
                kf6-ki18n-devel kf6-kguiaddons-devel libepoxy-devel \
                kf6-kglobalaccel-devel kf6-kcmutils-devel kf6-kconfigwidgets-devel \
                kf6-kdeclarative-devel kdecoration-devel wayland-devel libdrm-devel
            ;;
        zypper)
            # Source: same upstream READMEs, openSUSE Wayland dependency lists.
            _ensure_packages cmake-full gcc-c++ kf6-extra-cmake-modules \
                kcoreaddons-devel kguiaddons-devel kconfigwidgets-devel \
                kwindowsystem-devel ki18n-devel kiconthemes-devel kpackage-devel \
                frameworkintegration-devel kcmutils-devel kirigami2-devel \
                "cmake(KF6Config)" "cmake(KF6CoreAddons)" "cmake(KF6FrameworkIntegration)" \
                "cmake(KF6GuiAddons)" "cmake(KF6I18n)" "cmake(KF6KCMUtils)" \
                "cmake(KF6KirigamiPlatform)" "cmake(KF6WindowSystem)" "cmake(Qt6Core)" \
                "cmake(Qt6DBus)" "cmake(Qt6Quick)" "cmake(Qt6Svg)" "cmake(Qt6Widgets)" \
                "cmake(Qt6Xml)" "cmake(Qt6UiTools)" "cmake(KF6Crash)" "cmake(KF6GlobalAccel)" \
                "cmake(KF6KIO)" "cmake(KF6Service)" "cmake(KF6Notifications)" \
                libepoxy-devel kwin6-devel
            ;;
    esac
}

# ============================================================================
# Kvantum theming engine
#
# kwin-effects-forceblur ("Better Blur") used to be installed here too, but
# it's gone: it's the same fork lineage as Glass (see below) and shares its
# exact kwinrc config group, "Effect-blurplus" — running both means whichever
# configures last silently overwrites the other's settings. It was also
# separately known to fail to build against several kwin releases (missing
# wayland/blur.h). Glass already covers the dock; general window blur isn't
# handled by this script.
# ============================================================================

install_kvantum() {
    _step 3 "Installing Kvantum..."
    case "$PKG_MANAGER" in
        pacman) _ensure_packages kvantum ;;
        apt)    _ensure_packages qt6-style-kvantum ;;
        dnf)    _ensure_packages kvantum ;;
        zypper) _ensure_packages kvantum-manager ;;
    esac
}

# ============================================================================
# MacTahoe icon theme
# ============================================================================

install_mactahoe_icon_theme() {
    # MacTahoe-icon-theme's own install.sh copies the base variant here
    # (confirmed by reading it) — if it's already there, skip reinstalling.
    local marker="$HOME/.local/share/icons/MacTahoe"
    if [[ -d "$marker" ]]; then
        _step 4 "MacTahoe icon theme already installed, skipping."
        return
    fi

    _step 4 "Installing MacTahoe icon theme..."
    _clone_or_skip https://github.com/vinceliuice/MacTahoe-icon-theme.git MacTahoe-icon-theme
    _run_vendor_installer MacTahoe-icon-theme
}

print_post_install_instructions() {
    cat <<'EOF'

To apply the theme:
  System Settings > Colors & Themes > Global Theme > MacTahoe-dark

The Glass dock/panel effect is enabled and configured automatically — see
above for confirmation, or check System Settings > Apps & Windows > Desktop
Effects if it doesn't look active.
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

    _step 5 "Building/installing the Glass KWin effect..."
    _build_kwin_plugin "$repo_url" glass "glass*.so"

    _step 6 "Writing KWin blur/refraction configuration..."
    _glass_configure_kwin "$refraction_strength"

    _step 7 "Adding window rule for the panel (${dock_opacity}% opacity)..."
    _glass_add_dock_rule "$dock_opacity"

    _step 8 "Activating the effect..."
    _glass_activate_effect

    echo "Done. If 'Glass' isn't active, enable it under"
    echo "System Settings > Apps & Windows > Desktop Effects."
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
    # Only meaningful in physically-based mode. RefractionBevelIntensity
    # (real range 5-15) scales the silhouette tilt — pushed toward the high
    # end for a pronounced rounded-lens edge instead of a flat pane.
    # RefractionOffsetStrength (real range 0-20) pulls content sideways based
    # on position within the window — the "things visibly shift as they pass
    # behind the glass" parallax that reads as real depth, not just blur.
    kwriteconfig6 --file kwinrc --group "$group" --key RefractionBevelIntensity --type int 13
    kwriteconfig6 --file kwinrc --group "$group" --key RefractionOffsetStrength --type double 11
    # A faint white base tint (~8% alpha) plus auto-adjust so its strength
    # scales with whatever's behind the panel instead of sitting at a fixed
    # opacity — closer to how real Liquid Glass's tint responds to content
    # rather than looking like a flat color wash.
    kwriteconfig6 --file kwinrc --group "$group" --key TintColor "#15FFFFFF"
    kwriteconfig6 --file kwinrc --group "$group" --key AutoTintAlpha --type bool true
    kwriteconfig6 --file kwinrc --group "$group" --key AutoTintAlphaMin --type int 5
    kwriteconfig6 --file kwinrc --group "$group" --key AutoTintAlphaMax --type int 25
    # Brighter edges add a subtle specular rim, matching the highlighted
    # bevel real glass gets from light hitting its curved edge.
    # EdgeLightingDock is an *exclude* checkbox ("Don't apply brighter to
    # dock") despite the name — false here means the dock is NOT excluded,
    # i.e. it does get the edge lighting. Confirmed against the actual KCM
    # UI label, not guessed from the key name.
    kwriteconfig6 --file kwinrc --group "$group" --key EdgeLighting --type bool true
    kwriteconfig6 --file kwinrc --group "$group" --key EdgeLightingDock --type bool false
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
    install_kwin_build_deps
    install_kvantum
    install_mactahoe_icon_theme
    install_liquid_glass_dock
    print_post_install_instructions
}




git clone https://github.com/vinceliuice/WhiteSur-wallpapers.git
cd WhiteSur-wallpapers
chmod +x install-wallpapers.sh
./install-wallpapers.sh





main
echo ""
echo ""
echo "your install is finished if there is any problems please report it on my github"
echo""
echo"also there are alot of macos wallpapers in the wallpapers setting"
