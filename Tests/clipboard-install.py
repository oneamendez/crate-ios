# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""Run with Ubuntu's python3, python3-gi and libglib2.0-bin."""
import os
from pathlib import Path
import subprocess
import tempfile


source = Path(__file__).resolve().parents[1] / "Guest" / "Clipboard"
uuid = "clipboard@crate.local"

if not 1000 <= os.getuid() < 65534:
    raise SystemExit("Run as a regular desktop user")

with tempfile.TemporaryDirectory() as home:
    root = Path(home)
    env = dict(PATH="/usr/bin:/bin", HOME=home, XDG_DATA_HOME=home,
               GSETTINGS_BACKEND="keyfile", GSETTINGS_SCHEMA_DIR=home)
    (root / "test.gschema.xml").write_text("""
        <schemalist>
          <schema id="org.gnome.shell" path="/org/gnome/shell/">
            <key name="enabled-extensions" type="as"><default>['other']</default></key>
            <key name="disabled-extensions" type="as">
              <default>['off', 'clipboard@crate.local']</default>
            </key>
            <key name="disable-user-extensions" type="b"><default>true</default></key>
          </schema>
        </schemalist>
    """)
    subprocess.run(["glib-compile-schemas", "--strict", home], check=True, env=env)

    def settings(action, *args):
        return subprocess.check_output(
            ["gsettings", action, "org.gnome.shell", *args], env=env, text=True
        ).strip()

    def install():
        subprocess.run(["/usr/bin/python3", "-I", "-B", source / "install.py"],
                       env=env, check=True, timeout=10)

    dest = root / "gnome-shell" / "extensions" / uuid
    install()
    assert not dest.exists()
    settings("set", "disable-user-extensions", "false")
    install()
    before = {f.name: f.stat().st_ino for f in dest.iterdir()}
    assert set(before) == {"extension.js", "channel.js", "metadata.json"}
    install()
    assert before == {f.name: f.stat().st_ino for f in dest.iterdir()}
    (dest / "channel.js").write_text("old version")
    install()
    for name in before:
        assert (dest / name).read_bytes() == (source / name).read_bytes()
    assert settings("get", "enabled-extensions") == f"['other', '{uuid}']"
    assert settings("get", "disabled-extensions") == "['off']"
    print("GNOME policy, fresh install, repeat login and update passed.")
