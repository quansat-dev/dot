//! Engine control plane: portable protocol and framing.

const std = @import("std");

pub const protocol = @import("protocol.zig");
pub const frame = @import("frame.zig");

pub const Protocol = protocol;
pub const Frame = frame;

test {
    std.testing.refAllDecls(@This());
    std.testing.refAllDecls(protocol);
    std.testing.refAllDecls(frame);
    _ = @import("loopback.test.zig");
}
