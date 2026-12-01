//! Report activity to stdout / stderr

const std = @import("std");
const shared = struct {
    pub const app = @import("app.zig");
    pub const activity = @import("activity.zig");
    pub const event = @import("event.zig");
};

pub const Reporter = struct {
    context: ?*anyopaque = null,
    on_event: *const fn (ctx: ?*anyopaque, event: shared.event.Event) void,
    on_activity: *const fn (ctx: ?*anyopaque, event: shared.activity.Activity) void,
};

pub const DebugReporter = struct {
    last_app_id: shared.app.AppString = shared.app.AppString.init(),
    has_last_app: bool = false,

    pub fn init() DebugReporter {
        return .{};
    }

	// TODO: move to some other interface, i don't quite like writing &reporter.reporter()
    pub fn reporter(self: *DebugReporter) Reporter {
        return .{
            .context = @ptrCast(self),
            .on_activity = onActivity,
            .on_event = onEvent,
        };
    }

    fn onEvent(ctx: ?*anyopaque, event: shared.event.Event) void {
        const self: *DebugReporter = @ptrCast(@alignCast(ctx.?));
        const app = event.meta().app orelse shared.app.App.init();
        const app_id = app.id.slice();
        const app_name = app.name.slice();
        switch (event) {
            .key => |e| {
                std.debug.print(
                    "key {s} code={d} app={s} id={s}\n",
                    .{
                        if (e.detail.action == .press) "press" else "release",
                        e.detail.code,
                        app_name,
                        app_id,
                    },
                );
            },
            inline else => |e| {
                if (!self.appChanged(app_id)) return;
                self.rememberApp(app_id);
                std.debug.print(
                    "mouse move x={d} y={d} app={s} id={s}\n",
                    .{ e.detail.x, e.detail.y, app_name, app_id },
                );
            },
        }
    }

    pub fn appChanged(self: *const DebugReporter, app_id: []const u8) bool {
        if (!self.has_last_app) return true;
        return !std.mem.eql(u8, self.last_app_id.slice(), app_id);
    }

    pub fn rememberApp(self: *DebugReporter, app_id: []const u8) void {
        self.last_app_id.set(app_id);
        self.has_last_app = true;
    }

    fn onActivity(_: ?*anyopaque, _: shared.activity.Activity) void {
        std.debug.print("got some event", .{});
    }
};
