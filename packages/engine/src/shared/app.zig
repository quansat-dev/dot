const std = @import("std");

pub const unknown_app_string = "<unknown>";

pub const AppString = struct {
    pub const capacity = 128;

    bytes: [capacity]u8,
    len: usize,

    pub fn init() AppString {
        var a: AppString = undefined;
        a.set(unknown_app_string);
        return a;
    }

    pub fn set(self: *AppString, value: []const u8) void {
        const n = @min(value.len, self.bytes.len);
        @memcpy(self.bytes[0..n], value[0..n]);
        self.len = n;
    }

    pub fn slice(self: *const AppString) []const u8 {
        return self.bytes[0..self.len];
    }
};

pub const App = struct {
    /// Human-readable label for logging/UI.
    /// Empty means unknown.
    name: AppString,

    /// Stable application identifier supplied by the platform/app.
    ///
    /// X11: WM_CLASS class (fallback: instance)
    /// Wayland: xdg_toplevel app_id
    /// macOS: CFBundleIdentifier
    /// Windows: AppUserModelID / package family name / executable fallback
    ///
    /// Empty means unknown. Best-effort, not guaranteed globally unique.
    id: AppString,

    pub fn init() App {
        return .{
            .name = AppString.init(),
            .id = AppString.init(),
        };
    }
};

test "AppString is <unknown> on init" {
    const appString = AppString.init();
    try std.testing.expectEqualStrings(unknown_app_string, appString.slice());
}

test "App has name & id as <unknown> on init" {
    const appString = App.init();
    try std.testing.expectEqualStrings(unknown_app_string, appString.id.slice());
    try std.testing.expectEqualStrings(unknown_app_string, appString.name.slice());
}
