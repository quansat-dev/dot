const std = @import("std");

pub const version = std.SemanticVersion{
    .major = 1,
    .minor = 0,
    .patch = 0,
    .pre = "next.0",
};

/// As the protocol evolves, modify this to advertise the correct
/// compatible version range
pub const compatible_version_range = std.SemanticVersion.Range{
    .max = version,
    .min = version,
};
pub const max_payload_len: usize = 64 * 1024;

// ==================================
// HELPERS
// ==================================
pub fn compatible(protocol_version: []const u8) !bool {
    const semantic = try std.SemanticVersion.parse(protocol_version);
    return compatible_version_range.includesVersion(semantic);
}

pub const EncodeError = error{OutOfMemory};
fn encode_json(allocator: std.mem.Allocator, value: anytype) EncodeError![]u8 {
    return std.json.Stringify.valueAlloc(allocator, value, .{
        .emit_null_optional_fields = false,
    });
}

pub const DecodeError = error{
    InvalidJson,
    InvalidSchema,
    PayloadTooLong,
    OutOfMemory,
};

fn decode_json(comptime T: type, allocator: std.mem.Allocator, bytes: []const u8) DecodeError!std.json.Parsed(T) {
    return std.json.parseFromSlice(T, allocator, bytes, .{
        .allocate = .alloc_always,
        .max_value_len = max_payload_len,
    }) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.SyntaxError,
        error.UnexpectedEndOfInput,
        error.BufferUnderrun,
        => error.InvalidJson,
        error.ValueTooLong => error.PayloadTooLong,
        error.UnexpectedToken,
        error.InvalidNumber,
        error.Overflow,
        error.InvalidEnumTag,
        error.DuplicateField,
        error.UnknownField,
        error.MissingField,
        error.LengthMismatch,
        error.InvalidCharacter,
        => error.InvalidSchema,
    };
}

// ==================================
// REQUESTS
// ==================================
pub const ClientInfo = struct {
    id: []const u8,
    version: []const u8,
};

pub const Request = union(enum) {
    hello: HelloRequest,
    ping: void,
    status: void,
    shutdown: void,

    pub fn decode(allocator: std.mem.Allocator, bytes: []const u8) DecodeError!std.json.Parsed(Request) {
        return decode_json(Request, allocator, bytes);
    }

    pub fn encode(self: *const Request, allocator: std.mem.Allocator) EncodeError![]u8 {
        return encode_json(allocator, self);
    }
};

// ==================================
// RESPONSES
// ==================================
pub const ServerInfo = struct {
    version: []const u8,
};

pub const Response = union(enum) {
    ok: Ok,
    @"error": ErrorBody,

    pub fn decode(allocator: std.mem.Allocator, bytes: []const u8) DecodeError!std.json.Parsed(Response) {
        return decode_json(Response, allocator, bytes);
    }

    pub fn encode(self: *const Response, allocator: std.mem.Allocator) EncodeError![]u8 {
        return encode_json(allocator, self);
    }
};

pub const ErrorBody = struct {
    code: ErrorCode,
    message: []const u8,
};

pub const ErrorCode = enum {
    bad_request,
    unsupported_protocol,
    handshake_required,
    unavailable,
    unimplemented,
    internal,
};

pub const Ok = union(enum) {
    hello: HelloResponse,
    pong: void,
    status: StatusResponse,
    shutdown: ShutdownResponse,
};

// ==================================
// HELLO
// ==================================
pub const HelloRequest = struct {
    /// protocol version
    protocol_version: []const u8,
    client: ClientInfo,
};
pub const HelloResponse = struct {
    /// protocol version
    protocol_version: []const u8,
    server: ServerInfo,
};

// ==================================
// STATUS
// ==================================
pub const StatusResponse = struct {
    pid: u32,
    started_at_ms: u64,
};

// ==================================
// SHUTDOWN
// ==================================
pub const ShutdownResponse = struct {
    accepted: bool = true,
};

test {
    std.testing.refAllDecls(@import("protocol.test.zig"));
}
