//! XKB-backed mapping from X11 keycodes to W3C codes.
//!
//! The map is built once at startup from the server's keyboard description.
//! XKB key names identify physical key positions, so ordinary layout switches
//! (US, AZERTY, QWERTZ, ...) do not change the result.

const std = @import("std");

const shared = @import("engine").lib.shared;
const x11 = struct {
    pub const c = @import("x11_c");
    pub const table = @import("./keymap_table.zig");
};

pub const Keymap = struct {
    pub const InitOptions = struct {
        display: *x11.c.Display,
        logger: *const shared.Logger,
    };

    codes: [256]shared.Event.KeyboardCode = @splat(.Unidentified),
    logger: *const shared.Logger,

    /// Builds a keycode map from the XKB description on `display`.
    ///
    /// If XKB introspection fails, falls back to the static evdev/X11 table.
    pub fn init(options: InitOptions) !Keymap {
        var keymap = Keymap{
            .logger = options.logger,
        };

        const desc = x11.c.XkbGetKeyboard(
            options.display,
            x11.c.XkbGBN_KeyNamesMask | x11.c.XkbGBN_ClientSymbolsMask,
            x11.c.XkbUseCoreKbd,
        ) orelse {
            try options.logger.log(.warn, "x11: XKB keyboard description unavailable; using static fallback\n", .{});
            keymap.loadFallback();
            return keymap;
        };
        defer x11.c.XkbFreeKeyboard(desc, 0, x11.c.True);

        try keymap.loadFromXkb(desc);
        return keymap;
    }

    fn loadFallback(self: *Keymap) void {
        for (&self.codes, 0..) |*code, keycode| {
            code.* = x11.table.fromX11Keycode(@intCast(keycode));
        }
    }

    fn loadFromXkb(self: *Keymap, desc: *x11.c.XkbDescRec) !void {
        const keys_ptr = if (desc.names) |n| n[0].keys else null;
        if (keys_ptr == null) {
            try self.logger.log(.warn, "x11: XKB key names unavailable; using static fallback\n", .{});
            self.loadFallback();
            return;
        }

        const min_keycode: usize = desc.min_key_code;
        const max_keycode: usize = desc.max_key_code;
        var unmapped: [256]u8 = undefined;
        var unmapped_len: usize = 0;

        var keycode = min_keycode;
        while (keycode <= max_keycode) : (keycode += 1) {
            if (keycode >= self.codes.len) break;

            const raw_name: []const u8 = @ptrCast(keys_ptr[keycode].name[0..]);
            const name = std.mem.sliceTo(raw_name, 0);
            const trimmed = std.mem.trim(u8, name, " ");
            if (trimmed.len == 0) continue;

            var code = x11.table.fromXkbName(trimmed);
            if (code == .Unidentified) {
                if (firstKeysym(desc, keycode)) |keysym| {
                    code = x11.table.fromMediaKeysym(keysym);
                }
            }

            self.codes[keycode] = code;
            if (code == .Unidentified and unmapped_len < unmapped.len) {
                unmapped[unmapped_len] = @intCast(keycode);
                unmapped_len += 1;
            }
        }

        if (unmapped_len > 0) {
            try self.logger.log(.warn, "x11: {d} unmapped keycodes:", .{unmapped_len});
            for (unmapped[0..unmapped_len]) |keycode_id| {
                try self.logger.log(.warn, " {d}", .{keycode_id});
            }
            try self.logger.log(.warn, "\n", .{});
        }
    }

    pub fn get(self: *const Keymap, keycode: u8) shared.Event.KeyboardCode {
        if (keycode >= 256) return .Unidentified;
        return self.codes[keycode];
    }
};

/// Returns the first-level keysym for `keycode`, if available.
fn firstKeysym(desc: *const x11.c.XkbDescRec, keycode: usize) ?u32 {
    const map_ptr = desc.map;
    if (map_ptr == null) return null;
    const map = &map_ptr[0];

    const key_sym_map = map.key_sym_map;
    const syms = map.syms;
    if (key_sym_map == null or syms == null) return null;

    const sym_map = key_sym_map[keycode];
    const offset: usize = sym_map.offset;
    if (offset >= @as(usize, @intCast(map.num_syms))) return null;
    return @intCast(syms[offset]);
}

// FIXME: we should probably extract this whole thing into its own package, say w3c-code,
// for better and encapsulation and maintainability
