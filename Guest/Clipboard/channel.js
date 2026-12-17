import Gio from 'gi://Gio';
import GioUnix from 'gi://GioUnix';
import GLib from 'gi://GLib';

const LIMIT = 256 * 1024;
const PREFIX = 'CC1 TEXT ';
const MAX_LINE = PREFIX.length + 4 * Math.ceil(LIMIT / 3);

export class Channel {
    constructor(device, receive, disconnected) {
        this._receive = receive;
        this._disconnected = disconnected;
        this._cancel = new Gio.Cancellable();
        this._partial = '';
        this._file = device.open_readwrite(null);
        const fd = this._file.get_input_stream().get_fd();
        this._input = new GioUnix.InputStream({fd, close_fd: false});
        this._output = new GioUnix.OutputStream({fd, close_fd: false});
        // Keep the tty open while setting raw mode so it cannot reset on last close.
        const setup = Gio.Subprocess.new(['/usr/bin/stty', '-F', device.get_path(),
            'raw', '-echo', 'min', '1', 'time', '0'], Gio.SubprocessFlags.STDERR_SILENCE);
        setup.wait_check_async(this._cancel, (proc, result) => {
            if (this._cancel.is_cancelled())
                return;
            try {
                proc.wait_check_finish(result);
                this._read();
                this._write('\nCC1 READY\n');
            } catch {
                this._disconnected();
            }
        });
    }

    _read() {
        this._input.read_bytes_async(16384, GLib.PRIORITY_DEFAULT, this._cancel, (input, result) => {
            if (this._cancel.is_cancelled())
                return;
            try {
                const chunk = input.read_bytes_finish(result);
                if (!chunk.get_size())
                    return this._disconnected();
                const lines = new TextDecoder().decode(chunk.get_data()).split('\n');
                for (const [index, part] of lines.entries()) {
                    if (this._partial !== null)
                        this._partial = this._partial.length + part.length <= MAX_LINE
                            ? this._partial + part : null;
                    if (index < lines.length - 1) {
                        this._accept(this._partial);
                        this._partial = '';
                    }
                }
                this._read();
            } catch {
                this._disconnected();
            }
        });
    }

    _accept(line) {
        if (!line?.startsWith(PREFIX))
            return;
        const encoded = line.slice(PREFIX.length);
        const bytes = GLib.base64_decode(encoded);
        if (!bytes.length || bytes.length > LIMIT || GLib.base64_encode(bytes) !== encoded)
            return;
        let text;
        try {
            text = new TextDecoder('utf-8', {fatal: true}).decode(bytes);
        } catch {
            return;
        }
        if (!text.includes('\0'))
            this._receive(text);
    }

    send(text) {
        if (!text || text.length > LIMIT || text.includes('\0'))
            return;
        const bytes = new TextEncoder().encode(text);
        if (bytes.length <= LIMIT)
            this._write(PREFIX + GLib.base64_encode(bytes) + '\n');
    }

    _write(line) {
        if (this._writing) {
            this._next = line;
            return;
        }
        this._writing = new TextEncoder().encode(line);
        this._output.write_all_async(this._writing, GLib.PRIORITY_DEFAULT, this._cancel, (out, result) => {
            if (this._cancel.is_cancelled())
                return;
            try {
                out.write_all_finish(result);
                this._writing = null;
                if (this._next) {
                    const next = this._next;
                    this._next = null;
                    this._write(next);
                }
            } catch {
                this._disconnected();
            }
        });
    }

    close() {
        this._cancel.cancel();
        this._file.close(null);
    }
}
