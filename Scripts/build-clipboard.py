# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""Build a deterministic Linux newc initramfs fragment without host ownership."""
from pathlib import Path
import sys

SOURCE = Path(__file__).resolve().parents[1] / "Guest" / "Clipboard"


def archive():
    output = bytearray()

    def entry(name, mode, data=b""):
        path = name.encode("ascii") + b"\0"
        # inode, mode, uid, gid, nlink, mtime, size, dev/rdev, namesize, check
        fields = (len(output) + 1, mode, 0, 0, 1, 0, len(data), 0, 0, 0, 0, len(path), 0)
        output.extend(b"070701" + b"".join(b"%08x" % x for x in fields))
        output.extend(path)
        output.extend(bytes(-len(output) % 4))
        output.extend(data)
        output.extend(bytes(-len(output) % 4))

    def add(name, path):
        entry(path, 0o100644, (SOURCE / name).read_bytes().replace(b"\r\n", b"\n"))

    # This is the first archive. Include parents before files, and leave
    # /init and all generated script lists to the stock archive.
    for folder in ("conf", "conf/conf.d", "scripts", "crate-clipboard"):
        entry(folder, 0o40755)
    for file in ("metadata.json", "channel.js", "extension.js", "install.py",
                 "71-crate-clipboard.rules", "50-crate-clipboard.conf"):
        add(file, "crate-clipboard/" + file)
    add("local-boot.sh", "scripts/crate-clipboard")
    add("boot.conf", "conf/conf.d/crate-clipboard")
    entry("TRAILER!!!", 0)
    output.extend(bytes(-len(output) % 512))
    return bytes(output)


if __name__ == "__main__":
    Path(sys.argv[1]).write_bytes(archive())
