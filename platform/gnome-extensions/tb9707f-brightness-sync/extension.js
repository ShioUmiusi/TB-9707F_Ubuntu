import Gio from 'gi://Gio';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';

/*
 * mutter 50 exposes org.gnome.Mutter.DisplayConfig.Backlight and updates it on
 * SetBacklight(), but the shell's brightnessManager only listens for the
 * MetaBacklight GObject's notify::brightness, which this path does not emit, so
 * the Quick Settings slider keeps its old position (upstream: mutter#4244,
 * gnome-shell#7349; measured on 50.1-0ubuntu2.5).
 *
 * Rather than poking the scales by hand, re-run the manager's own monitor-change
 * path: it rebuilds the scales from fresh monitor objects, re-reads the
 * backlights, and ends with emit('changed'), which is what makes the slider
 * widget re-read scale.value (js/ui/status/brightness.js).
 */

export default class BrightnessSyncExtension extends Extension {
    enable() {
        this._busy = false;
        log('brightness-sync: v4 enabled');
        this._sub = Gio.DBus.session.signal_subscribe(
            'org.gnome.Mutter.DisplayConfig',
            'org.freedesktop.DBus.Properties',
            'PropertiesChanged',
            '/org/gnome/Mutter/DisplayConfig',
            null,
            Gio.DBusSignalFlags.NONE,
            () => this._refresh());
    }

    disable() {
        if (this._sub) {
            Gio.DBus.session.signal_unsubscribe(this._sub);
            this._sub = null;
        }
    }

    _refresh() {
        if (this._busy)
            return;
        this._busy = true;
        try {
            const bm = Main.brightnessManager;
            if (!bm)
                return;
            const before = bm._globalScale?.value;
            bm._monitorsChanged();
            log(`brightness-sync: refreshed scale ${before} -> ${bm._globalScale?.value}`);
        } catch (e) {
            logError(e, 'brightness-sync');
        } finally {
            this._busy = false;
        }
    }
}
