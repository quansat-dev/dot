const std = @import("std");
const lib = @import("root.zig");
const shared = @import("engine").lib.shared;

fn initTestMeta() lib.Event.Metadata {
    return .{
        .app = shared.App.init(),
        .time = shared.Timestamp.now(std.testing.io),
    };
}

test ".as correctly classifies events" {
    const meta = initTestMeta();

    var event: lib.Event = .{
        .key = .{
            .meta = meta,
            .detail = .{
                .code = .Escape,
            },
        },
    };
    try std.testing.expectEqual(event.key, event.as(.key));
    try std.testing.expectEqual(null, event.as(.click));
    try std.testing.expectEqual(null, event.as(.motion));

    event = .{
        .click = .{
            .meta = meta,
            .detail = .{
                .button = 0,
                .x = 0,
                .y = 0,
            },
        },
    };
    try std.testing.expectEqual(null, event.as(.key));
    try std.testing.expectEqual(event.click, event.as(.click));
    try std.testing.expectEqual(null, event.as(.motion));

    event = .{
        .motion = .{
            .meta = meta,
            .detail = .{
                .x = 0,
                .y = 0,
            },
        },
    };
    try std.testing.expectEqual(null, event.as(.key));
    try std.testing.expectEqual(null, event.as(.click));
    try std.testing.expectEqual(event.motion, event.as(.motion));
}

test ".meta correctly returns event metadata" {
    const meta = initTestMeta();

    var event: lib.Event = .{
        .key = .{
            .meta = meta,
            .detail = .{
                .code = .Escape,
            },
        },
    };
    try std.testing.expectEqual(meta, event.meta());

    event = .{
        .click = .{
            .meta = meta,
            .detail = .{
                .button = 0,
                .x = 0,
                .y = 0,
            },
        },
    };
    try std.testing.expectEqual(meta, event.meta());

    event = .{
        .motion = .{
            .meta = meta,
            .detail = .{
                .x = 0,
                .y = 0,
            },
        },
    };
    try std.testing.expectEqual(meta, event.meta());
}
