const std = @import("std");
const lib = @import("app.zig");

test "App.Identifier is <unknown> on init" {
    const appString = lib.App.Identifier.init();
    try std.testing.expectEqualStrings(lib.App.Identifier.unknown_app_string, appString.slice());
}

test "App has name & id as <unknown> on init" {
    const appString = lib.App.init();
    try std.testing.expectEqualStrings(lib.App.Identifier.unknown_app_string, appString.id.slice());
    try std.testing.expectEqualStrings(lib.App.Identifier.unknown_app_string, appString.name.slice());
}
