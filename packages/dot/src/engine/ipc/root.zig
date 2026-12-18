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
    => @import("platform/posix/root.zig"),
    else => @import("platform/unsupported.zig"),
};

pub const Connection = backend.Connection;
pub const Server = backend.Server;
pub const protocol = @import("protocol/protocol.zig");

test {
    std.testing.refAllDecls(@This());
    std.testing.refAllDecls(backend);
}
