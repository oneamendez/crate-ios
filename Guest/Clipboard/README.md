# Ubuntu clipboard helper

The app uses the engine's first virtio console (`/dev/hvc0`). The serial
console and its log stay separate. No network service is involved.

## What runs at boot

1. Xcode runs `Scripts/build-clipboard.py` to package the helper as a small
   Linux `newc` archive. When sharing is enabled, crate prepends this archive
   to a temporary copy of the initrd. The engine reads the copy at machine
   creation. The original initrd and the first-boot seed stay unchanged.
2. Ubuntu's initramfs-tools sources `boot.conf`. On a local boot with
   `crate.clipboard=1`, `local-boot.sh` loads Ubuntu's normal local boot
   functions and stages the helper, a udev rule and a systemd user unit
   drop-in under `/run`. The rule grants the active seat access to the console.
   The kernel command line also masks the serial login prompt on this port.
3. Before GNOME Shell starts, the session user runs `install.py`. It installs
   or updates `clipboard@crate.local` under the user's GNOME extensions
   directory and enables it. A failure here does not block the desktop.
   The helper skips system users and respects GNOME's global switch for
   disabling user extensions.

The extension targets GNOME Shell 50. It checks the kernel command line
before opening the console. After switching sharing off and starting the VM
again, the files under `/run` and the console are gone. The extension stays
in the user's profile and can be removed with GNOME Extensions.

## Wire format

After setting the terminal to raw mode, the extension sends `CC1 READY`.
Each side sends `CC1 TEXT ` followed by base64-encoded UTF-8 and a newline.
Empty strings, embedded NULs and payloads over 256 KiB are ignored. Both
ends finish partial writes and keep only the latest pending text. Treat the
VM as a peer that can read and replace clipboard text, including secrets.

## Checks

From the repository root on a Mac, run the framing, boot and settings tests
without booting a VM.

```sh
tmp=$(mktemp -d)
python3 Scripts/build-clipboard.py "$tmp/Clipboard.cpio"
xcrun swiftc Sources/Crate/Engine/ClipboardBoot.swift \
  Sources/Crate/Engine/ClipboardInbox.swift Sources/Crate/Model/Machine.swift \
  Sources/Crate/Model/Distribution.swift Tests/Clipboard.swift -o "$tmp/check"
"$tmp/check" "$tmp/Clipboard.cpio"
```

In Ubuntu, run `python3 Tests/clipboard-install.py` to check installation
in a temporary profile. On a device, start an existing Ubuntu VM with
sharing on and copy multiline text both ways. Then turn sharing off, stop
the VM, start it again and verify that the two clipboards are independent.
