# Arch Linux sandbox for developing/testing install.sh without touching a
# real KDE session.
#
# This CANNOT show you the theme or the Glass effect actually running —
# there's no display server, no D-Bus session bus, and no kwin/plasmashell
# process inside a container. What it's for: safely exercising the package
# installation, AUR build, and kwinrc/kwinrulesrc-writing logic in install.sh
# before running it for real. The D-Bus activation check and KWin reload
# already fail gracefully when no session exists, by design.
FROM archlinux:base-devel

# Docker Hub's archlinux image can ship a stale keyring; refresh it before
# installing anything else so pacman signature checks don't fail.
RUN pacman -Sy --noconfirm archlinux-keyring && \
    pacman -Syu --noconfirm --needed \
        git sudo cmake extra-cmake-modules qt6-tools kwin kconfig

# makepkg (used by install.sh for yay + AUR packages) refuses to run as
# root, so AUR builds need a real non-root user. Passwordless sudo is fine
# here — this is a disposable build sandbox, not a shared or persistent host.
RUN useradd -m -G wheel builder && \
    echo 'builder ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/builder && \
    chmod 0440 /etc/sudoers.d/builder

USER builder
WORKDIR /home/builder

# Pre-build yay so a `./install.sh` run inside the container starts from the
# same "already installed, skip" state a real second run on a host would.
RUN git clone https://aur.archlinux.org/yay.git && \
    cd yay && makepkg -si --noconfirm && \
    cd .. && rm -rf yay

WORKDIR /home/builder/macos-kde
COPY --chown=builder:builder install.sh README.md ./

CMD ["bash"]
