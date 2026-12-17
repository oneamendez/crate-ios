"""Install the bundled GNOME extension as the desktop user, once per version."""
import json
import os
from pathlib import Path
import tempfile

from gi.repository import Gio, GLib


UUID = "clipboard@crate.local"
SOURCE = Path(__file__).parent


def install():
    # The unit template also launches the login screen.
    if os.getuid() < 1000 or os.getuid() == 65534:
        return
    settings = Gio.Settings.new("org.gnome.shell")
    if settings.get_boolean("disable-user-extensions"):
        return  # Respect a desktop-wide policy, including GNOME safe mode.

    dest = Path(GLib.get_user_data_dir()) / "gnome-shell/extensions" / UUID
    if dest.is_symlink():
        return
    dest.mkdir(parents=True, exist_ok=True)
    metadata = dest / "metadata.json"
    if metadata.exists():
        old = json.loads(metadata.read_bytes())
        new = json.loads((SOURCE / "metadata.json").read_bytes())
        if old.get("uuid") != UUID or old.get("version", 0) > new["version"]:
            return

    # Replace only our own files. Publish metadata last, before enabling.
    for name in ("channel.js", "extension.js", "metadata.json"):
        data = (SOURCE / name).read_bytes()
        target = dest / name
        if target.is_symlink() or (target.exists() and not target.is_file()):
            return
        if target.exists() and target.read_bytes() == data:
            continue
        with tempfile.NamedTemporaryFile(dir=dest, delete=False) as stage:
            stage.write(data)
        try:
            os.replace(stage.name, target)
        finally:
            Path(stage.name).unlink(missing_ok=True)

    enabled = settings.get_strv("enabled-extensions")
    disabled = settings.get_strv("disabled-extensions")
    if UUID in disabled:
        settings.set_strv("disabled-extensions", [x for x in disabled if x != UUID])
    if UUID not in enabled:
        settings.set_strv("enabled-extensions", [*enabled, UUID])
    Gio.Settings.sync()


if __name__ == "__main__":
    install()
