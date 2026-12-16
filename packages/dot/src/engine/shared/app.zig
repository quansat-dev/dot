const std = @import("std");

pub const App = struct {
    pub const Identifier = struct {
        pub const unknown_app_string = "<unknown>";
        pub const capacity = 128;

        bytes: [capacity]u8,
        len: usize,

        pub fn init() Identifier {
            var a: Identifier = undefined;
            a.set(unknown_app_string);
            return a;
        }

        pub fn set(self: *Identifier, value: []const u8) void {
            const n = @min(value.len, self.bytes.len);
            @memcpy(self.bytes[0..n], value[0..n]);
            self.len = n;
        }

        pub fn slice(self: *const Identifier) []const u8 {
            return self.bytes[0..self.len];
        }

        pub fn eql(self: *const Identifier, another: ?*const Identifier) bool {
            if (another) |id| {
                return std.mem.eql(u8, self.slice(), id.slice());
            }
            return false;
        }
    };

    /// Human-readable label for logging/UI.
    /// Empty means unknown.
    name: Identifier,

    /// Stable application identifier supplied by the platform/app.
    ///
    /// X11: WM_CLASS class (fallback: instance)
    /// Wayland: xdg_toplevel app_id
    /// macOS: CFBundleIdentifier
    /// Windows: AppUserModelID / package family name / executable fallback
    ///
    /// Empty means unknown. Best-effort, not guaranteed globally unique.
    id: Identifier,

    pub fn init() App {
        return .{
            .name = Identifier.init(),
            .id = Identifier.init(),
        };
    }
};

test "App.Identifier is <unknown> on init" {
    const appString = App.Identifier.init();
    try std.testing.expectEqualStrings(App.Identifier.unknown_app_string, appString.slice());
}

test "App has name & id as <unknown> on init" {
    const appString = App.init();
    try std.testing.expectEqualStrings(App.Identifier.unknown_app_string, appString.id.slice());
    try std.testing.expectEqualStrings(App.Identifier.unknown_app_string, appString.name.slice());
}
