import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Meta from 'gi://Meta';
import St from 'gi://St';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import {Channel} from './channel.js';

export default class SharedClipboard extends Extension {
    enable() {
        const [, bytes] = GLib.file_get_contents('/proc/cmdline');
        if (!new TextDecoder().decode(bytes).split(/\s+/).includes('crate.clipboard=1'))
            return;

        this._retry = GLib.timeout_add_seconds(GLib.PRIORITY_DEFAULT, 3, () => {
            if (!this._channel)
                this._connect();
            return GLib.SOURCE_CONTINUE;
        });
        this._connect();
    }

    _connect() {
        const device = Gio.File.new_for_path('/dev/hvc0');
        if (!device.query_exists(null))
            return;
        const clipboard = St.Clipboard.get_default();
        const selection = global.display.get_selection();
        const type = St.ClipboardType.CLIPBOARD;
        let revision = 0;
        let received = null;
        try {
            this._channel = new Channel(device, text => {
                revision++;
                received = text;
                clipboard.set_text(type, text);
            }, () => this._disconnect());
        } catch {
            return; // The login session may not have been granted device access yet.
        }
        const channel = this._channel;
        this._owner = selection.connect('owner-changed', (_selection, kind, owner) => {
            if (kind !== Meta.SelectionType.SELECTION_CLIPBOARD)
                return;
            const current = ++revision;
            if (!owner)
                return;
            clipboard.get_text(type, (_clipboard, text) => {
                if (channel !== this._channel || current !== revision)
                    return;
                const echo = received === text;
                received = null;
                if (!echo && text)
                    channel.send(text);
            });
        });
    }

    _disconnect() {
        if (this._owner)
            global.display.get_selection().disconnect(this._owner);
        this._owner = 0;
        this._channel?.close();
        this._channel = null;
    }

    disable() {
        if (this._retry)
            GLib.Source.remove(this._retry);
        this._retry = 0;
        this._disconnect();
    }
}
