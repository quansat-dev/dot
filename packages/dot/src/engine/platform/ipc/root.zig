//! Transport selection for the engine control plane.

const std = @import("std");
const builtin = @import("builtin");
const contract = @import("contract.zig");

const backend = switch (builtin.os.tag) {
    .linux,
    .macos,
    .freebsd,
    .netbsd,
    .openbsd,
    .dragonfly,
    .illumos,
    => @import("posix.zig"),
    .windows => @import("windows.zig"),
    else => @import("unsupported.zig"),
};

pub const Address = contract.Address;
pub const BindError = contract.BindError;
pub const ConnectError = contract.ConnectError;
pub const AcceptError = contract.AcceptError;
pub const ReadError = contract.ReadError;
pub const WriteError = contract.WriteError;

pub const Listener = backend.Listener;
pub const Connection = backend.Connection;
pub const connect = backend.connect;

test {
    std.testing.refAllDecls(@This());
    std.testing.refAllDecls(backend);
}
