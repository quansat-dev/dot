const std = @import("std");

const shared = struct {
    pub const app = @import("app.zig");
    pub const activity = @import("activity.zig");
    pub const event = @import("event.zig");
    pub const key = @import("key.zig");
    pub const time = @import("time.zig");
};

/// Centralised logger
pub const Logger = struct {
    pub const Level = enum {
        @"error",
        warn,
        info,
        debug,

        pub fn includes(self: *const Level, level: Level) bool {
            return @backingInt(self.*) >= @backingInt(level);
        }
    };

    pub const InitOptions = struct {
        writer: *std.Io.Writer,
        level: Level = .info,
    };

    writer: *std.Io.Writer,
    level: Level,

    pub fn init(options: InitOptions) Logger {
        return .{
            .writer = options.writer,
            .level = options.level,
        };
    }

    pub fn log(self: *const Logger, level: Level, comptime fmt: []const u8, args: anytype) !void {
        if (!self.level.includes(level)) return;
        try self.writer.print(fmt, args);
        try self.writer.flush();
    }

    pub fn tick(self: *const Logger, now: *const shared.time.Timestamp) !void {
        if (!self.level.includes(.debug)) return;
        try self.writer.print("[tick@{s}]\n", .{now.iso()});
        try self.writer.flush();
    }

    pub fn event(self: *const Logger, e: *const shared.event.Event) !void {
        if (!self.level.includes(.debug)) return;
        const meta = e.meta();
        const app = meta.app orelse shared.app.App.init();
        const time = meta.time.iso();
        const app_id = app.id.slice();
        const app_name = app.name.slice();
        switch (e.*) {
            .key => |ev| {
                try self.writer.print(
                    "[event@{s}] key: code=\"{s}\" app_name=\"{s}\" app_id=\"{s}\"\n",
                    .{
                        time,
                        ev.detail.code.name(),
                        app_name,
                        app_id,
                    },
                );
                try self.writer.flush();
            },
            .click => |ev| {
                try self.writer.print(
                    "[event@{s}] mouse click: button=\"{d}\" x=\"{d}\" y=\"{d}\" app_name=\"{s}\" app_id=\"{s}\"\n",
                    .{ time, ev.detail.button, ev.detail.x, ev.detail.y, app_name, app_id },
                );
                try self.writer.flush();
            },
            .motion => |ev| {
                try self.writer.print(
                    "[event@{s}] mouse move: x=\"{d}\" y=\"{d}\" app_name=\"{s}\" app_id=\"{s}\"\n",
                    .{ time, ev.detail.x, ev.detail.y, app_name, app_id },
                );
                try self.writer.flush();
            },
        }
    }

    pub fn activity(self: *const Logger, a: *const shared.activity.Activity) !void {
        if (!self.level.includes(.info)) return;

        var num_keys: std.EnumSet(shared.key.Code) = .empty;
        var num_pressed: u32 = 0;
        for (a.keys.buckets[0..a.keys.len]) |*bucket| {
            // TODO: anyway to speed up this loop?
            for (std.enums.values(shared.key.Code)) |code| {
                const count = bucket.counts.getPtrConst(code).*;
                if (count > 0) {
                    num_pressed += count;
                    num_keys.insert(code);
                }
            }
        }

        const sec: u96 = blk: {
            const from = a.time.from orelse break :blk 0;
            const to = a.time.to orelse break :blk 0;
            break :blk @intCast(to.wall.raw.toSeconds() - from.wall.raw.toSeconds());
        };

        try self.writer.print("[activity@{s}] {d} presses over {d} unique keys across {d} apps in {d} seconds\n", .{
            if (a.time.to) |t| t.iso() else shared.time.Timestamp.invalid_str.*,
            num_pressed,
            num_keys.count(),
            a.keys.len,
            sec,
        });
        try self.writer.flush();
    }
};
