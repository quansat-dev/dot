const builtin = @import("builtin");
const build_options = @import("build_options");

pub const Input = switch (builtin.os.tag) {
    .linux => switch (build_options.protocol) {
        .x11 => @import("linux/x11/root.zig").Input,
        else => @import("unsupported.zig").Input,
    },
    else => @import("unsupported.zig").Input,
};

test {
    @import("std").testing.refAllDecls(@This());
}
