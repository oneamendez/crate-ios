# Sourced as the boot driver. Keep Ubuntu's root mount functions and all
# existing script order files. /run follows the root switch and is volatile.
BOOT=local
. /scripts/local
(
    umask 022
    cd /crate-clipboard &&
    mkdir -p /run/crate-clipboard /run/udev/rules.d /run/systemd/user/org.gnome.Shell@.service.d &&
    cp install.py metadata.json channel.js extension.js /run/crate-clipboard/ &&
    cp 71-crate-clipboard.rules /run/udev/rules.d/ &&
    cp 50-crate-clipboard.conf /run/systemd/user/org.gnome.Shell@.service.d/
) || echo "crate: clipboard setup unavailable, continuing local boot" >&2
