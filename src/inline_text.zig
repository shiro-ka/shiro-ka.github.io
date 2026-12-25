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

pub fn quoted(gpa: Allocator, s: []const u8) Allocator.Error![]const u8 {
    return std.mem.replaceOwned(u8, gpa, s, "\"", "&quot;");
}

fn tagEnd(s: []const u8, i: usize) ?usize {
    if (s[i] != '<') return null;
    return (std.mem.indexOfScalarPos(u8, s, i, '>') orelse return null) + 1;
}

fn closing(s: []const u8, start: usize, mark: []const u8) ?usize {
    var depth: usize = 0;
    var i = start;
    while (i < s.len) {
        if (tagEnd(s, i)) |end| {
            if (std.mem.startsWith(u8, s[i..], "</")) {
                if (depth == 0) return null;
                depth -= 1;
            } else if (!std.mem.startsWith(u8, s[i..], "<img ")) {
                depth += 1;
            }
            i = end;
            continue;
        }
        if (depth == 0 and i > start and std.mem.startsWith(u8, s[i..], mark)) return i;
        i += unicode.at(s, i).len;
    }
    return null;
}

pub const Link = struct {
    text: []const u8,
    target: []const u8,
    end: usize,
};

pub const Bracket = enum { image, link };

pub fn bracketLink(s: []const u8, open: usize, kind: Bracket) ?Link {
    var i = open;
    while (i < s.len and s[i] != ']') {
        i = if (kind == .link) tagEnd(s, i) orelse i + 1 else i + 1;
    }
    const text = s[open..i];
    if (kind == .link and text.len == 0) return null;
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
            if (bracketLink(s, i + 2, .image)) |link| {
                try out.print(gpa, "<img src=\"{s}\" alt=\"{s}\">", .{ try quoted(gpa, link.target), try quoted(gpa, link.text) });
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
        if (tagEnd(s, i)) |end| {
            try out.appendSlice(gpa, s[i..end]);
            i = end;
            continue;
        }
        if (s[i] == '[') {
            if (bracketLink(s, i + 1, .link)) |link| {
                try out.print(gpa, "<a href=\"{s}\">{s}</a>", .{ try quoted(gpa, link.target), link.text });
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
        if (tagEnd(s, i)) |end| {
            try out.appendSlice(gpa, s[i..end]);
            i = end;
            continue;
        }
        if (std.mem.startsWith(u8, s[i..], "**")) {
            if (closing(s, i + 2, "**")) |close| {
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

fn code(gpa: Allocator, s: []const u8) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < s.len) {
        if (tagEnd(s, i)) |end| {
            try out.appendSlice(gpa, s[i..end]);
            i = end;
            continue;
        }
        if (s[i] == '`' and i + 1 < s.len and s[i + 1] != '`') {
            if (closing(s, i + 1, "`")) |close| {
                try out.print(gpa, "<code>{s}</code>", .{s[i + 1 .. close]});
                i = close + 1;
                continue;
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
