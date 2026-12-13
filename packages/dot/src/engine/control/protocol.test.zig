const std = @import("std");
const protocol = @import("protocol.zig");

const allocator = std.testing.allocator;

fn expectEncoded(expected: []const u8, actual: []const u8) !void {
    try std.testing.expectEqualStrings(expected, actual);
}

test "version one is compatible" {
    try std.testing.expect(protocol.compatible(1));
    try std.testing.expect(!protocol.compatible(0));
    try std.testing.expect(!protocol.compatible(2));
}

test "ping request has a tagged-union envelope" {
    const bytes = try protocol.encodeRequest(allocator, .{ .ping = {} });
    defer allocator.free(bytes);

    try expectEncoded("{\"ping\":{}}", bytes);

    var parsed = try protocol.decodeRequest(allocator, bytes);
    defer parsed.deinit();
    try std.testing.expectEqual(protocol.Request.ping, std.meta.activeTag(parsed.value));
}

test "hello request round-trips" {
    const pending = protocol.Request{ .hello = .{
        .protocol_version = 1,
        .client = .{ .name = "dot-cli", .version = "0.0.1" },
        .capabilities = &.{ "ping", "status" },
    } };
    const bytes = try protocol.encodeRequest(allocator, pending);
    defer allocator.free(bytes);

    try expectEncoded(
        "{\"hello\":{\"protocol_version\":1,\"client\":{\"name\":\"dot-cli\",\"version\":\"0.0.1\"},\"capabilities\":[\"ping\",\"status\"]}}",
        bytes,
    );

    var parsed = try protocol.decodeRequest(allocator, bytes);
    defer parsed.deinit();

    const hello = parsed.value.hello;
    try std.testing.expectEqual(@as(u16, 1), hello.protocol_version);
    try std.testing.expectEqualStrings("dot-cli", hello.client.name);
    try std.testing.expectEqualStrings("0.0.1", hello.client.version);
    try std.testing.expectEqual(@as(usize, 2), hello.capabilities.len);
    try std.testing.expectEqualStrings("ping", hello.capabilities[0]);
    try std.testing.expectEqualStrings("status", hello.capabilities[1]);
}

test "pong response has a nested ok envelope" {
    const bytes = try protocol.encodeResponse(allocator, .{ .ok = .{ .pong = {} } });
    defer allocator.free(bytes);

    try expectEncoded("{\"ok\":{\"pong\":{}}}", bytes);

    var parsed = try protocol.decodeResponse(allocator, bytes);
    defer parsed.deinit();
    try std.testing.expectEqual(protocol.Ok.pong, std.meta.activeTag(parsed.value.ok));
}

test "status response omits null detail and decodes defaults" {
    const pending = protocol.Response{ .ok = .{ .status = .{
        .pid = 1234,
        .phase = .running,
        .started_at_ms = 1_760_000_000_000,
        .uptime_ms = 1234,
        .version = "0.0.1",
        .protocol_version = 1,
        .capabilities = &.{ "ping", "status", "shutdown" },
    } } };
    const bytes = try protocol.encodeResponse(allocator, pending);
    defer allocator.free(bytes);

    try expectEncoded(
        "{\"ok\":{\"status\":{\"pid\":1234,\"phase\":\"running\",\"started_at_ms\":1760000000000,\"uptime_ms\":1234,\"version\":\"0.0.1\",\"protocol_version\":1,\"capabilities\":[\"ping\",\"status\",\"shutdown\"]}}}",
        bytes,
    );

    var parsed = try protocol.decodeResponse(allocator, bytes);
    defer parsed.deinit();

    const status = parsed.value.ok.status;
    try std.testing.expectEqual(@as(u32, 1234), status.pid);
    try std.testing.expectEqual(protocol.Phase.running, status.phase);
    try std.testing.expectEqual(@as(?[]const u8, null), status.detail);
}

test "status response includes a failure detail when set" {
    const pending = protocol.Response{ .ok = .{ .status = .{
        .pid = 1,
        .phase = .failed,
        .started_at_ms = 0,
        .uptime_ms = 0,
        .version = "0.0.1",
        .protocol_version = 1,
        .detail = "listen failed",
    } } };
    const bytes = try protocol.encodeResponse(allocator, pending);
    defer allocator.free(bytes);

    try expectEncoded(
        "{\"ok\":{\"status\":{\"pid\":1,\"phase\":\"failed\",\"started_at_ms\":0,\"uptime_ms\":0,\"version\":\"0.0.1\",\"protocol_version\":1,\"capabilities\":[],\"detail\":\"listen failed\"}}}",
        bytes,
    );
}

test "error response uses the error envelope" {
    const bytes = try protocol.encodeResponse(allocator, .{ .@"error" = .{
        .code = .bad_request,
        .message = "invalid JSON",
    } });
    defer allocator.free(bytes);

    try expectEncoded("{\"error\":{\"code\":\"bad_request\",\"message\":\"invalid JSON\"}}", bytes);

    var parsed = try protocol.decodeResponse(allocator, bytes);
    defer parsed.deinit();
    try std.testing.expectEqual(protocol.ErrorCode.bad_request, parsed.value.@"error".code);
    try std.testing.expectEqualStrings("invalid JSON", parsed.value.@"error".message);
}

test "shutdown response round-trips" {
    const bytes = try protocol.encodeResponse(allocator, .{ .ok = .{ .shutdown = .{ .accepted = true } } });
    defer allocator.free(bytes);

    try expectEncoded("{\"ok\":{\"shutdown\":{\"accepted\":true}}}", bytes);
}

test "malformed JSON is rejected" {
    try std.testing.expectError(
        protocol.DecodeError.InvalidJson,
        protocol.decodeRequest(allocator, "{"),
    );
    try std.testing.expectError(
        protocol.DecodeError.InvalidJson,
        protocol.decodeRequest(allocator, "not json"),
    );
}

test "unknown methods are rejected" {
    try std.testing.expectError(
        protocol.DecodeError.InvalidJson,
        protocol.decodeRequest(allocator, "{\"subscribe\":{}}"),
    );
}

test "missing required fields are rejected" {
    try std.testing.expectError(
        protocol.DecodeError.InvalidJson,
        protocol.decodeRequest(allocator, "{\"hello\":{}}"),
    );
}

test "missing optional fields decode with defaults" {
    const bytes = "{\"hello\":{\"protocol_version\":1,\"client\":{\"name\":\"c\",\"version\":\"1\"}}}";
    var parsed = try protocol.decodeRequest(allocator, bytes);
    defer parsed.deinit();

    try std.testing.expectEqual(@as(usize, 0), parsed.value.hello.capabilities.len);
}

test "void payloads require an empty object" {
    try std.testing.expectError(
        protocol.DecodeError.InvalidJson,
        protocol.decodeRequest(allocator, "{\"ping\":null}"),
    );
}
