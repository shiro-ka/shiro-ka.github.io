const std = @import("std");
const Allocator = std.mem.Allocator;
const unicode = @import("unicode.zig");

pub fn escape(gpa: Allocator, s: []const u8) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (s) |c| switch (c) {
        '&' => try out.appendSlice(gpa, "&amp;"),
        '<' => try out.appendSlice(gpa, "&lt;"),
        '>' => try out.appendSlice(gpa, "&gt;"),
        else => try out.append(gpa, c),
    };
    return out.items;
}

pub fn escapeQuotes(gpa: Allocator, s: []const u8) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (s) |c| switch (c) {
        '&' => try out.appendSlice(gpa, "&amp;"),
        '<' => try out.appendSlice(gpa, "&lt;"),
        '>' => try out.appendSlice(gpa, "&gt;"),
        '"' => try out.appendSlice(gpa, "&quot;"),
        '\'' => try out.appendSlice(gpa, "&#x27;"),
        else => try out.append(gpa, c),
    };
    return out.items;
}

pub const Link = struct {
    text: []const u8,
    target: []const u8,
    end: usize,
};

pub fn bracketLink(s: []const u8, open: usize, allow_empty_text: bool) ?Link {
    var i = open;
    while (i < s.len and s[i] != ']') i += 1;
    const text = s[open..i];
    if (!allow_empty_text and text.len == 0) return null;
    if (i + 1 >= s.len or s[i] != ']' or s[i + 1] != '(') return null;
    const target_start = i + 2;
    var j = target_start;
    while (j < s.len and s[j] != ')') {
        const c = unicode.at(s, j);
        if (unicode.isSpace(c.code)) break;
        j += c.len;
    }
    if (j == target_start or j >= s.len or s[j] != ')') return null;
    return .{ .text = text, .target = s[target_start..j], .end = j + 1 };
}

fn images(gpa: Allocator, s: []const u8) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < s.len) {
        if (s[i] == '!' and i + 1 < s.len and s[i + 1] == '[') {
            if (bracketLink(s, i + 2, true)) |link| {
                try out.print(gpa, "<img src=\"{s}\" alt=\"{s}\">", .{ link.target, link.text });
                i = link.end;
                continue;
            }
        }
        try out.append(gpa, s[i]);
        i += 1;
    }
    return out.items;
}

fn links(gpa: Allocator, s: []const u8) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < s.len) {
        if (s[i] == '[') {
            if (bracketLink(s, i + 1, false)) |link| {
                try out.print(gpa, "<a href=\"{s}\">{s}</a>", .{ link.target, link.text });
                i = link.end;
                continue;
            }
        }
        try out.append(gpa, s[i]);
        i += 1;
    }
    return out.items;
}

fn strong(gpa: Allocator, s: []const u8) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < s.len) {
        if (std.mem.startsWith(u8, s[i..], "**")) {
            if (closingStars(s, i + 2)) |close| {
                try out.print(gpa, "<strong>{s}</strong>", .{s[i + 2 .. close]});
                i = close + 2;
                continue;
            }
        }
        try out.append(gpa, s[i]);
        i += 1;
    }
    return out.items;
}

fn closingStars(s: []const u8, start: usize) ?usize {
    if (start >= s.len or s[start] == '\n') return null;
    var j = start + unicode.at(s, start).len;
    while (j < s.len) {
        if (std.mem.startsWith(u8, s[j..], "**")) return j;
        if (s[j] == '\n') return null;
        j += 1;
    }
    return null;
}

fn code(gpa: Allocator, s: []const u8) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < s.len) {
        if (s[i] == '`') {
            if (std.mem.indexOfScalarPos(u8, s, i + 1, '`')) |close| {
                if (close > i + 1) {
                    try out.print(gpa, "<code>{s}</code>", .{s[i + 1 .. close]});
                    i = close + 1;
                    continue;
                }
            }
        }
        try out.append(gpa, s[i]);
        i += 1;
    }
    return out.items;
}

pub fn render(gpa: Allocator, text: []const u8) Allocator.Error![]const u8 {
    return code(gpa, try strong(gpa, try links(gpa, try images(gpa, try escape(gpa, text)))));
}
