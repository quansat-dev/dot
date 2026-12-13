const std = @import("std");

pub const lib = struct {
    pub const shared = @import("shared/root.zig");
    pub const platform = @import("platform/root.zig");
    pub const control = @import("control/root.zig");
};

pub const Logger = lib.shared.Logger;
pub const Engine = @import("engine.zig").Engine;
pub const bo = @import("build_options");

test {
    std.testing.refAllDecls(@This());
    std.testing.refAllDecls(lib.platform);
    std.testing.refAllDecls(lib.control);
}
