const std = @import("std");
const Allocator = std.mem.Allocator;
const unicode = @import("unicode.zig");
const lists = @import("lists.zig");
const Grid = @import("tree.zig").Grid;
const Problem = @import("problem.zig").Problem;
const Error = @import("problem.zig").Error;

pub const Extracted = struct {
    grid: ?Grid,
    rest: []const u8,
};

const Span = struct { start: usize, end: usize };

pub fn extract(gpa: Allocator, body: []const u8) Allocator.Error!Extracted {
    var spans: std.ArrayList(Span) = .empty;
    var quoted = false;
    var depth: usize = 0;
    var start: usize = 0;
    for (body, 0..) |c, i| {
        if (c == '"') {
            quoted = !quoted;
        } else if (quoted) {
            continue;
        } else if (c == '(') {
            if (depth == 0) start = i;
            depth += 1;
        } else if (c == ')') {
            if (depth > 0) {
                depth -= 1;
                if (depth == 0) try spans.append(gpa, .{ .start = start, .end = i + 1 });
            }
        }
    }
    if (spans.items.len == 0) return .{ .grid = null, .rest = body };

    const first = spans.items[0];
    var grid: Grid = .{ .cols = unicode.strip(body[first.start + 1 .. first.end - 1]), .rows = "" };
    var used = first;
    if (spans.items.len > 1) {
        const second = spans.items[1];
        if (std.mem.eql(u8, unicode.strip(body[first.end..second.start]), "x")) {
            grid.rows = unicode.strip(body[second.start + 1 .. second.end - 1]);
            used = .{ .start = first.start, .end = second.end };
        }
    }
    const rest = try std.mem.concat(gpa, u8, &.{ body[0..used.start], " ", body[used.end..] });
    return .{ .grid = grid, .rest = rest };
}

pub fn splitTracks(gpa: Allocator, spec: []const u8) Allocator.Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var buf: std.ArrayList(u8) = .empty;
    var depth: isize = 0;
    var i: usize = 0;
    while (i < spec.len) {
        const c = unicode.at(spec, i);
        if (c.code == '(') depth += 1 else if (c.code == ')') depth -= 1;
        if (unicode.isSpace(c.code) and depth == 0) {
            if (buf.items.len > 0) {
                try out.append(gpa, buf.items);
                buf = .empty;
            }
        } else {
            try buf.appendSlice(gpa, spec[i .. i + c.len]);
        }
        i += c.len;
    }
    if (buf.items.len > 0) try out.append(gpa, buf.items);
    return out.items;
}

const keywords = [_][]const u8{ "_", "auto", "fr", "min-content", "max-content", "none" };
const units = [_][]const u8{ "fr", "px", "rem", "em", "%", "vh", "vw", "dvh", "dvw", "ch", "pt" };
const functions = [_][]const u8{ "minmax", "repeat", "fit-content", "calc", "clamp", "min", "max", "var" };

fn skipDigits(t: []const u8, from: usize) usize {
    var i = from;
    while (i < t.len) {
        const c = unicode.at(t, i);
        if (!unicode.isDecimal(c.code)) break;
        i += c.len;
    }
    return i;
}

fn isLength(t: []const u8) bool {
    var i = skipDigits(t, 0);
    if (i == 0) return false;
    if (i < t.len and t[i] == '.') {
        const after = skipDigits(t, i + 1);
        if (after > i + 1) i = after;
    }
    return lists.contains(&units, t[i..]);
}

fn isFunction(t: []const u8) bool {
    if (std.mem.indexOfScalar(u8, t, '\n') != null) return false;
    for (functions) |name| {
        if (t.len >= name.len + 2 and std.mem.startsWith(u8, t, name) and t[name.len] == '(' and t[t.len - 1] == ')') return true;
    }
    return false;
}

pub fn isTrack(t: []const u8) bool {
    return lists.contains(&keywords, t) or isLength(t) or isFunction(t);
}

pub fn track(gpa: Allocator, problem: *Problem, spec: []const u8, where: []const u8) Error![]const u8 {
    var parts: std.ArrayList([]const u8) = .empty;
    for (try splitTracks(gpa, spec)) |t| {
        if (!isTrack(t)) {
            const comma = if (std.mem.indexOfScalar(u8, t, ',') != null) "（カンマは使わない）" else "";
            return problem.fail("{s}: `{s}` はトラックとして読めない。空白で区切って _ / fr / 2rem / minmax(0, 1fr) のように書く{s}", .{ where, t, comma });
        }
        const shown = if (std.mem.eql(u8, t, "_")) "auto" else if (std.mem.eql(u8, t, "fr")) "1fr" else t;
        try parts.append(gpa, shown);
    }
    return lists.join(gpa, parts.items, " ");
}
