# Arch Linux sandbox for developing/testing install.sh without touching a
# real KDE session.
#
# This CANNOT show you the theme or the Glass effect actually running —
# there's no display server, no D-Bus session bus, and no kwin/plasmashell
# process inside a container. What it's for: safely exercising the package
# installation, source build, and kwinrc/kwinrulesrc-writing logic in
# install.sh before running it for real. The D-Bus activation check and KWin
# reload already fail gracefully when no session exists, by design.
FROM archlinux:base-devel

# Docker Hub's archlinux image can ship a stale keyring; refresh it before
# installing anything else so pacman signature checks don't fail.
RUN pacman -Sy --noconfirm archlinux-keyring && \
    pacman -Syu --noconfirm --needed \
        git sudo cmake extra-cmake-modules qt6-tools kwin kconfig

# install.sh doesn't use sudo-requiring AUR builds anymore (kvantum is an
# official package, Glass builds straight from source with plain pacman
# deps), but sudo is still needed for pacman/cmake install steps. Passwordless
# is fine here — this is a disposable build sandbox, not a shared host.
RUN useradd -m -G wheel builder && \
    echo 'builder ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/builder && \
    chmod 0440 /etc/sudoers.d/builder

USER builder
WORKDIR /home/builder/macos-kde
# WORKDIR creates the directory as root even after USER switches to builder
# (a known Docker quirk) — without this, install.sh can't git-clone anything
# into its own working directory at runtime.
RUN sudo chown builder:builder /home/builder/macos-kde
COPY --chown=builder:builder install.sh README.md ./

CMD ["bash"]
