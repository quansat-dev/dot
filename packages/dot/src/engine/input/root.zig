const builtin = @import("builtin");

const bo = @import("engine").bo;

pub const Input = switch (builtin.os.tag) {
    .linux => switch (bo.protocol) {
        .x11 => @import("platform/linux/x11/root.zig").Input,
        else => @import("platform/unsupported.zig").Input,
    },
    else => @import("platform/unsupported.zig").Input,
};

test {
    @import("std").testing.refAllDecls(@This());
}
