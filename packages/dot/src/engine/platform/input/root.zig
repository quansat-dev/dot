const builtin = @import("builtin");

const bo = @import("engine").bo;

pub const Input = switch (builtin.os.tag) {
    .linux => switch (bo.protocol) {
        .x11 => @import("linux/x11/root.zig").Input,
        else => @import("unsupported.zig").Input,
    },
    else => @import("unsupported.zig").Input,
};

test {
    @import("std").testing.refAllDecls(@This());
}
