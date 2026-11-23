import Gio from 'gi://Gio';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';

/*
 * mutter 50 exposes org.gnome.Mutter.DisplayConfig.Backlight and updates it on
 * SetBacklight(), but the shell's brightnessManager only listens to the
 * MetaBacklight GObject's notify::brightness, which this path does not emit, so
 * the Quick Settings slider keeps showing its old position. Verified on
 * 50.1-0ubuntu2.5: sysfs and DisplayConfig.Backlight both change, the slider
 * does not (upstream: mutter#4244, gnome-shell#7349).
 *
 * Fix from outside the shell: on every Backlight change, push the relative
 * value into Main.brightnessManager's global scale. The slider is bound to that
 * scale's notify::value (js/ui/status/brightness.js), so it moves with it.
 */

export default class BrightnessSyncExtension extends Extension {
    enable() {
        this._sub = Gio.DBus.session.signal_subscribe(
            'org.gnome.Mutter.DisplayConfig',
            'org.freedesktop.DBus.Properties',
            'PropertiesChanged',
            '/org/gnome/Mutter/DisplayConfig',
            null,
            Gio.DBusSignalFlags.NONE,
            () => this._sync());

        // also do it once at start, in case we were enabled after a change
        this._sync();
    }

    disable() {
        if (this._sub) {
            Gio.DBus.session.signal_unsubscribe(this._sub);
            this._sub = null;
        }
    }

    _sync() {
        try {
            const bm = Main.brightnessManager;
            if (!bm)
                return;
            const mon = global.backend.get_current_logical_monitor();
            if (!mon)
                return;
            const backlight = mon.get_monitors()
                .filter(m => m.is_active())
                .map(m => m.get_backlight())
                .find(b => b !== null && b !== undefined);
            if (!backlight)
                return;

            const min = backlight.brightnessMin;
            const max = backlight.brightnessMax;
            if (max <= min)
                return;
            const rel = (backlight.brightness - min) / (max - min);

            const scale = bm._globalScale;
            if (scale && Math.abs(scale.value - rel) > 0.005)
                scale.value = rel;
            else
                bm._sync({showOSD: false});
        } catch (e) {
            logError(e, 'brightness-sync');
        }
    }
}
