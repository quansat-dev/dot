//! Placeholder transport adapter for platforms not yet supported.
//!
//! Replace the build selection for those targets with a real backend later.

const std = @import("std");
const contract = @import("contract.zig");

pub const Listener = struct {
    pub fn bind(_: std.Io, _: contract.Address) contract.BindError!Listener {
        return error.UnsupportedOS;
    }

    pub fn accept(_: *Listener) contract.AcceptError!Connection {
        return error.UnsupportedOS;
    }

    pub fn interrupt(_: *Listener) void {}

    pub fn deinit(_: *Listener) void {}

    pub fn path(_: *const Listener) []const u8 {
        return "";
    }
};

pub const Connection = struct {
    pub fn read(_: *Connection, _: []u8, _: std.Io.Timeout) contract.ReadError!usize {
        return error.UnsupportedOS;
    }

    pub fn readExact(_: *Connection, _: []u8, _: std.Io.Timeout) contract.ReadError!void {
        return error.UnsupportedOS;
    }

    pub fn writeAll(_: *Connection, _: []const u8, _: std.Io.Timeout) contract.WriteError!void {
        return error.UnsupportedOS;
    }

    pub fn shutdown(_: *Connection) void {}

    pub fn close(_: *Connection) void {}
};

pub fn connect(_: std.Io, _: contract.Address) contract.ConnectError!Connection {
    return error.UnsupportedOS;
}
