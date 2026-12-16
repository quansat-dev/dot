const std = @import("std");

const FileReport = struct {
    path: []const u8,
    covered: usize,
    total: usize,
    uncovered: []const u8,
    percent: f64,
};

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;

    var args = init.minimal.args.iterate();
    _ = args.next();

    var prefix: []const u8 = "";
    var min_percent: ?f64 = null;
    var check_only = false;
    var json_path: ?[]const u8 = null;
    while (args.next()) |arg| {
        if (std.mem.startsWith(u8, arg, "--prefix=")) {
            prefix = arg["--prefix=".len..];
        } else if (std.mem.startsWith(u8, arg, "--min=")) {
            min_percent = std.fmt.parseFloat(f64, arg["--min=".len..]) catch return error.InvalidMinimum;
        } else if (std.mem.eql(u8, arg, "--check")) {
            check_only = true;
        } else if (json_path == null) {
            json_path = arg;
        } else {
            return error.UnexpectedArgument;
        }
    }
    const path = json_path orelse return error.MissingReport;

    var wbuf: [8192]u8 = undefined;
    var stdout_writer = std.Io.File.Writer.init(.stdout(), io, &wbuf);
    const out = &stdout_writer.interface;
    defer out.flush() catch {};

    const contents = try std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(64 * 1024 * 1024));
    const root = try std.json.parseFromSliceLeaky(std.json.Value, arena, contents, .{});

    const coverage = switch (root) {
        .object => |object| object.get("coverage") orelse return error.InvalidReport,
        else => return error.InvalidReport,
    };
    const files = switch (coverage) {
        .object => |object| object,
        else => return error.InvalidReport,
    };

    var reports: std.ArrayList(FileReport) = .empty;
    var file_it = files.iterator();
    while (file_it.next()) |entry| {
        const lines = switch (entry.value_ptr.*) {
            .object => |object| object,
            else => continue,
        };

        var covered: usize = 0;
        var total: usize = 0;
        var uncovered: std.ArrayList(usize) = .empty;
        var line_it = lines.iterator();
        while (line_it.next()) |line_entry| {
            const line = std.fmt.parseInt(usize, line_entry.key_ptr.*, 10) catch continue;
            const hits = hitsOf(line_entry.value_ptr.*);
            total += 1;
            if (hits > 0) {
                covered += 1;
            } else {
                try uncovered.append(arena, line);
            }
        }
        std.mem.sort(usize, uncovered.items, {}, std.sort.asc(usize));

        try reports.append(arena, .{
            .path = try std.fmt.allocPrint(arena, "{s}{s}", .{ prefix, entry.key_ptr.* }),
            .covered = covered,
            .total = total,
            .uncovered = try formatUncovered(arena, uncovered.items),
            .percent = percent(covered, total),
        });
    }
    std.mem.sort(FileReport, reports.items, {}, lessThan);

    // Gate mode: no table, just the threshold check over the same reports the
    // table's "All files" row is built from. Kept separate from the table run
    // so the table output is emitted by a step that succeeds.
    if (check_only) {
        const min = min_percent orelse return error.MissingMinimum;
        var covered: usize = 0;
        var total: usize = 0;
        for (reports.items) |report| {
            covered += report.covered;
            total += report.total;
        }
        // Compare against the value the table prints, so a report showing
        // 44.56% passes `--min=44.56`.
        const shown = @round(percent(covered, total) * 100.0) / 100.0;
        if (shown < min) {
            var err_buf: [256]u8 = undefined;
            var stderr_writer = std.Io.File.Writer.init(.stderr(), io, &err_buf);
            const err = &stderr_writer.interface;
            try err.print("coverage {d:.2}% is below the required {d:.2}%\n", .{ shown, min });
            try err.flush();
            std.process.exit(1);
        }
        return;
    }

    var name_width: usize = "File".len;
    var covered_width: usize = 1;
    var total_width: usize = 1;
    var lines_width: usize = "Lines".len;
    var uncovered_width: usize = "Uncovered line #s".len;
    var covered_sum: usize = 0;
    var total_sum: usize = 0;
    for (reports.items) |report| {
        name_width = @max(name_width, report.path.len);
        covered_width = @max(covered_width, digits(report.covered));
        total_width = @max(total_width, digits(report.total));
        uncovered_width = @max(uncovered_width, report.uncovered.len);
        covered_sum += report.covered;
        total_sum += report.total;
    }
    name_width = @min(name_width, 64);
    lines_width = @max(lines_width, covered_width + 1 + total_width);

    try out.print("\nCoverage report\n\n", .{});
    try rule(out, name_width, 7, lines_width, uncovered_width);
    try out.writeAll(" ");
    try padRight(out, "File", name_width);
    try out.writeAll(" | ");
    try padLeft(out, "% Lines", 7);
    try out.writeAll(" | ");
    try padLeft(out, "Lines", lines_width);
    try out.writeAll(" | ");
    try out.writeAll("Uncovered line #s");
    try out.writeAll("\n");
    try rule(out, name_width, 7, lines_width, uncovered_width);

    for (reports.items) |report| {
        try out.writeAll(" ");
        try writeName(out, report.path, name_width);

        var pct_buf: [16]u8 = undefined;
        const pct = try std.fmt.bufPrint(&pct_buf, "{d:.2}", .{report.percent});
        try out.writeAll(" | ");
        try padLeft(out, pct, 7);

        var lines_buf: [32]u8 = undefined;
        const lines = try std.fmt.bufPrint(&lines_buf, "{d}/{d}", .{ report.covered, report.total });
        try out.writeAll(" | ");
        try padLeft(out, lines, lines_width);

        try out.writeAll(" | ");
        try out.writeAll(report.uncovered);
        try out.writeAll("\n");
    }

    try rule(out, name_width, 7, lines_width, uncovered_width);

    const percent_sum = percent(covered_sum, total_sum);

    try out.writeAll(" ");
    try padRight(out, "All files", name_width);

    var pct_buf: [16]u8 = undefined;
    const pct = try std.fmt.bufPrint(&pct_buf, "{d:.2}", .{percent_sum});
    try out.writeAll(" | ");
    try padLeft(out, pct, 7);

    var lines_buf: [32]u8 = undefined;
    const lines = try std.fmt.bufPrint(&lines_buf, "{d}/{d}", .{ covered_sum, total_sum });
    try out.writeAll(" | ");
    try padLeft(out, lines, lines_width);

    try out.writeAll(" |");
    try out.writeAll("\n");
}

fn percent(covered: usize, total: usize) f64 {
    if (total == 0) return 100.0;
    return @as(f64, @floatFromInt(covered)) * 100.0 / @as(f64, @floatFromInt(total));
}

fn hitsOf(value: std.json.Value) i64 {
    return switch (value) {
        .integer => |hits| hits,
        .number_string => |text| std.fmt.parseInt(i64, text, 10) catch 0,
        .float => |hits| @intFromFloat(hits),
        else => 0,
    };
}

fn formatUncovered(allocator: std.mem.Allocator, lines: []const usize) ![]const u8 {
    const max_length = 40;
    var allocating: std.Io.Writer.Allocating = .init(allocator);
    const out = &allocating.writer;

    var index: usize = 0;
    var first = true;
    while (index < lines.len) {
        var last = index;
        while (last + 1 < lines.len and lines[last + 1] == lines[last] + 1) last += 1;

        var buf: [48]u8 = undefined;
        const range = if (index == last)
            try std.fmt.bufPrint(&buf, "{d}", .{lines[index]})
        else
            try std.fmt.bufPrint(&buf, "{d}-{d}", .{ lines[index], lines[last] });

        if (!first and allocating.written().len + 2 + range.len > max_length) {
            try out.writeAll(", ...");
            break;
        }
        if (!first) try out.writeAll(", ");
        try out.writeAll(range);
        first = false;
        index = last + 1;
    }
    if (first) try out.writeAll("-");

    return allocating.toOwnedSlice();
}

fn digits(value: usize) usize {
    var remaining = value;
    var count: usize = 1;
    while (remaining >= 10) : (remaining /= 10) count += 1;
    return count;
}

fn lessThan(_: void, a: FileReport, b: FileReport) bool {
    return std.mem.lessThan(u8, a.path, b.path);
}

fn writeName(out: *std.Io.Writer, path: []const u8, width: usize) !void {
    if (path.len <= width) {
        try padRight(out, path, width);
        return;
    }
    if (width <= 3) {
        try padRight(out, path[0..width], width);
        return;
    }
    try out.writeAll(path[0 .. width - 3]);
    try out.writeAll("...");
}

fn rule(out: *std.Io.Writer, name_width: usize, pct_width: usize, lines_width: usize, uncovered_width: usize) !void {
    try out.writeAll("-");
    try fill(out, '-', name_width);
    try out.writeAll("-+-");
    try fill(out, '-', pct_width);
    try out.writeAll("-+-");
    try fill(out, '-', lines_width);
    try out.writeAll("-+-");
    try fill(out, '-', uncovered_width);
    try out.writeAll("-\n");
}

fn fill(out: *std.Io.Writer, byte: u8, count: usize) !void {
    var remaining = count;
    while (remaining > 0) : (remaining -= 1) try out.writeByte(byte);
}

fn padLeft(out: *std.Io.Writer, text: []const u8, width: usize) !void {
    if (text.len < width) try fill(out, ' ', width - text.len);
    try out.writeAll(text);
}

fn padRight(out: *std.Io.Writer, text: []const u8, width: usize) !void {
    try out.writeAll(text);
    if (text.len < width) try fill(out, ' ', width - text.len);
}
