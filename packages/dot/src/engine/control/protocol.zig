//! Portable control protocol, version 1.
//!
//! Messages are JSON tagged unions. The active field name is the JSON key, so
//! requests are shaped as `{"ping":{}}` and responses as
//! `{"ok":{"pong":{}}}`.

const std = @import("std");

pub const version: u16 = 1;
pub const max_payload_len: usize = 64 * 1024;

pub const Request = union(enum) {
    hello: Hello,
    ping: void,
    status: void,
    shutdown: void,
};

pub const Response = union(enum) {
    ok: Ok,
    @"error": ErrorBody,
};

pub const Ok = union(enum) {
    hello: HelloAck,
    pong: void,
    status: Status,
    shutdown: ShutdownAck,
};

pub const ClientInfo = struct {
    name: []const u8,
    version: []const u8,
};

pub const ServerInfo = struct {
    name: []const u8,
    version: []const u8,
};

pub const Hello = struct {
    protocol_version: u16,
    client: ClientInfo,
    capabilities: []const []const u8 = &.{},
};

pub const HelloAck = struct {
    protocol_version: u16,
    server: ServerInfo,
    capabilities: []const []const u8 = &.{},
};

pub const Phase = enum {
    starting,
    running,
    failed,
};

pub const Status = struct {
    pid: u32,
    phase: Phase,
    started_at_ms: u64,
    uptime_ms: u64,
    version: []const u8,
    protocol_version: u16,
    capabilities: []const []const u8 = &.{},
    detail: ?[]const u8 = null,
};

pub const ShutdownAck = struct {
    accepted: bool = true,
};

pub const ErrorCode = enum {
    bad_request,
    unsupported_protocol,
    unsupported_capability,
    handshake_required,
    unavailable,
    unimplemented,
    internal,
};

pub const ErrorBody = struct {
    code: ErrorCode,
    message: []const u8,
};

pub const DecodeError = error{ InvalidJson, OutOfMemory };

pub fn compatible(protocol_version: u16) bool {
    return protocol_version == version;
}

pub fn encodeRequest(allocator: std.mem.Allocator, request: Request) error{OutOfMemory}![]u8 {
    return encode(allocator, request);
}

pub fn encodeResponse(allocator: std.mem.Allocator, response: Response) error{OutOfMemory}![]u8 {
    return encode(allocator, response);
}

pub fn decodeRequest(allocator: std.mem.Allocator, bytes: []const u8) DecodeError!std.json.Parsed(Request) {
    return decode(Request, allocator, bytes);
}

pub fn decodeResponse(allocator: std.mem.Allocator, bytes: []const u8) DecodeError!std.json.Parsed(Response) {
    return decode(Response, allocator, bytes);
}

fn encode(allocator: std.mem.Allocator, value: anytype) error{OutOfMemory}![]u8 {
    return std.json.Stringify.valueAlloc(allocator, value, .{
        .emit_null_optional_fields = false,
    });
}

fn decode(comptime T: type, allocator: std.mem.Allocator, bytes: []const u8) DecodeError!std.json.Parsed(T) {
    return std.json.parseFromSlice(T, allocator, bytes, .{
        .allocate = .alloc_always,
        .max_value_len = max_payload_len,
    }) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => error.InvalidJson,
    };
}

test {
    std.testing.refAllDecls(@import("protocol.test.zig"));
}
