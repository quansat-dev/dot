//! Transport selection for the engine control plane.

const std = @import("std");
const builtin = @import("builtin");

const backend = switch (builtin.os.tag) {
    .linux,
    .macos,
    .freebsd,
    .netbsd,
    .openbsd,
    .dragonfly,
    .illumos,
    => @import("backend/posix/root.zig"),
    else => @import("backend/unsupported.zig"),
};

pub const Address = @import("./backend/contract.zig").Address;
pub const Connection = backend.Connection;
pub const Listener = backend.Listener;
pub const protocol = @import("protocol/protocol.zig");
pub const frame = @import("frame/frame.zig");

test {
    std.testing.refAllDecls(@This());
    std.testing.refAllDecls(backend);
}
