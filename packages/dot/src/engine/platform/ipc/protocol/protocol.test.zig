const std = @import("std");

pub const lib = @import("protocol.zig");

// ===============================================================================
// TEST HELPERS
// ===============================================================================
fn expectEncoding(
    comptime Message: type,
    expected_json: []const u8,
    value: Message,
) !void {
    const allocator = std.testing.allocator;

    const json = try value.encode(allocator);
    defer allocator.free(json);

    try std.testing.expectEqualStrings(expected_json, json);

    const decoded = try Message.decode(allocator, json);
    defer decoded.deinit();

    try std.testing.expectEqualDeep(value, decoded.value);
}

// ===============================================================================
// PROTOCOL VERSION COMPATIBILITY CHECK
// ===============================================================================
pub fn versionToSlice(ver: std.SemanticVersion) ![]const u8 {
    return std.testing.allocator.print("{f}", .{ver});
}

test "same versions mean compatible" {
    const str = try versionToSlice(lib.version);
    defer std.testing.allocator.free(str);
    try std.testing.expectEqual(true, try lib.compatible(str));
}

test "invalid semantic string is rejected" {
    try std.testing.expectError(
        error.InvalidVersion,
        lib.compatible("not-a-semantic-version"),
    );
}

test "version newer than advertised range is rejected" {
    var v = lib.version;
    v.patch += 1;
    try std.testing.expect(&v != &lib.version);
    const str = try versionToSlice(v);
    defer std.testing.allocator.free(str);
    try std.testing.expectEqual(false, try lib.compatible(str));
}

test "version older than advertised range is rejected" {
    var v = lib.version;
    v.major -= 1;
    try std.testing.expect(&v != &lib.version);
    const str = try versionToSlice(v);
    defer std.testing.allocator.free(str);
    try std.testing.expectEqual(false, try lib.compatible(str));
}

// ===============================================================================
// HELLO
// ===============================================================================
test "can encode and decode hello request and response" {
    const allocator = std.testing.allocator;
    const fixture = @embedFile("__fixtures__/hello.request.json");
    const request = lib.Request{
        .hello = .{
            .protocol_version = "1.2.3",
            .client = .{
                .id = "foo",
                .version = "0.0.1",
            },
        },
    };

    const decoded = try lib.Request.decode(allocator, fixture);
    defer decoded.deinit();
    try std.testing.expectEqualDeep(request, decoded.value);

    try expectEncoding(
        lib.Request,
        "{\"hello\":{\"protocol_version\":\"1.2.3\",\"client\":{\"id\":\"foo\",\"version\":\"0.0.1\"}}}",
        request,
    );
    try expectEncoding(
        lib.Response,
        "{\"ok\":{\"hello\":{\"protocol_version\":\"1.2.3\",\"server\":{\"version\":\"0.0.1\"}}}}",
        .{
            .ok = .{
                .hello = .{
                    .protocol_version = "1.2.3",
                    .server = .{
                        .version = "0.0.1",
                    },
                },
            },
        },
    );
}

// ===============================================================================
// PING
// ===============================================================================
test "can encode and decode ping request and pong response" {
    try expectEncoding(lib.Request, "{\"ping\":{}}", .{ .ping = {} });
    try expectEncoding(lib.Response, "{\"ok\":{\"pong\":{}}}", .{ .ok = .{ .pong = {} } });
}

// ===============================================================================
// STATUS
// ===============================================================================
test "can encode and decode status request and response" {
    try expectEncoding(lib.Request, "{\"status\":{}}", .{ .status = {} });
    try expectEncoding(
        lib.Response,
        "{\"ok\":{\"status\":{\"pid\":1234,\"started_at_ms\":1700000000000}}}",
        .{
            .ok = .{
                .status = .{
                    .pid = 1234,
                    .started_at_ms = 1700000000000,
                },
            },
        },
    );
}

// ===============================================================================
// SHUTDOWN
// ===============================================================================
test "can encode and decode shutdown request and response" {
    try expectEncoding(lib.Request, "{\"shutdown\":{}}", .{ .shutdown = {} });
    try expectEncoding(
        lib.Response,
        "{\"ok\":{\"shutdown\":{\"accepted\":true}}}",
        .{ .ok = .{ .shutdown = .{} } },
    );
    try expectEncoding(
        lib.Response,
        "{\"ok\":{\"shutdown\":{\"accepted\":false}}}",
        .{ .ok = .{ .shutdown = .{ .accepted = false } } },
    );

    // Omitting the accepted field defaults to true.
    const allocator = std.testing.allocator;
    const response = try lib.Response.decode(allocator, "{\"ok\":{\"shutdown\":{}}}");
    defer response.deinit();

    try std.testing.expectEqualDeep(lib.Response{
        .ok = .{ .shutdown = .{ .accepted = true } },
    }, response.value);
}

// ===============================================================================
// ERROR RESPONSES
// ===============================================================================
test "can encode and decode all error codes" {
    const allocator = std.testing.allocator;
    const codes = [_]lib.ErrorCode{
        .bad_request,
        .unsupported_protocol,
        .handshake_required,
        .unavailable,
        .unimplemented,
        .internal,
    };

    for (codes) |code| {
        const expected_json = try std.fmt.allocPrint(
            allocator,
            "{{\"error\":{{\"code\":\"{s}\",\"message\":\"failure\"}}}}",
            .{@tagName(code)},
        );
        defer allocator.free(expected_json);

        try expectEncoding(lib.Response, expected_json, .{
            .@"error" = .{
                .code = code,
                .message = "failure",
            },
        });
    }
}

// ===============================================================================
// DECODE & ENCODE ERRORS
// ===============================================================================
test "void payloads require an empty object" {
    const allocator = std.testing.allocator;
    try std.testing.expectError(
        lib.DecodeError.InvalidSchema,
        lib.Request.decode(allocator, "{\"ping\":null}"),
    );
}

test "invalid json is rejected" {
    const allocator = std.testing.allocator;
    try std.testing.expectError(
        error.InvalidJson,
        lib.Request.decode(allocator, "not json"),
    );
}

test "unexpected schema is rejected" {
    const allocator = std.testing.allocator;
    try std.testing.expectError(
        error.InvalidSchema,
        lib.Request.decode(allocator, "{\"unknown\":{}}"),
    );
}

test "oversized payload is rejected" {
    const allocator = std.testing.allocator;

    const value = try allocator.alloc(u8, lib.max_payload_len + 1);
    defer allocator.free(value);
    @memset(value, 'a');

    const json = try std.fmt.allocPrint(
        allocator,
        "{{\"hello\":{{\"protocol_version\":\"{s}\",\"client\":{{\"id\":\"foo\",\"version\":\"0.0.1\"}}}}}}",
        .{value},
    );
    defer allocator.free(json);

    try std.testing.expectError(
        error.PayloadTooLong,
        lib.Request.decode(allocator, json),
    );
}

test "decode propagates out of memory" {
    var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{
        .fail_index = 0,
    });

    try std.testing.expectError(
        error.OutOfMemory,
        lib.Request.decode(failing.allocator(), "{\"ping\":{}}"),
    );
}

test "encode propagates out of memory" {
    var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{
        .fail_index = 0,
    });

    const request = lib.Request{ .ping = {} };
    try std.testing.expectError(
        error.OutOfMemory,
        request.encode(failing.allocator()),
    );
}
