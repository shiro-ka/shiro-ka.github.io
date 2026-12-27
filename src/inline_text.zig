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
    if (std.mem.startsWith(u8, s[i..], "<code>")) {
        return (std.mem.indexOfPos(u8, s, i, "</code>") orelse return null) + "</code>".len;
    }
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
            } else if (!std.mem.startsWith(u8, s[i..], "<img ") and !std.mem.startsWith(u8, s[i..], "<code>")) {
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

pub const Bracket = enum { raw_image, image, link };

pub fn bracketLink(s: []const u8, open: usize, kind: Bracket) ?Link {
    var i = open;
    while (i < s.len and s[i] != ']') {
        if (kind == .image and s[i] == '<') return null;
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
        if (tagEnd(s, i)) |end| {
            try out.appendSlice(gpa, s[i..end]);
            i = end;
            continue;
        }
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

fn linkTargetEnd(s: []const u8, open: usize) ?usize {
    var i = open;
    while (i < s.len and s[i] != ')') {
        if (std.mem.startsWith(u8, s[i..], "![") and bracketLink(s, i + 2, .image) != null) return null;
        const c = unicode.at(s, i);
        if (unicode.isSpace(c.code)) return null;
        i += c.len;
    }
    return if (i > open and i < s.len) i + 1 else null;
}

fn code(gpa: Allocator, s: []const u8) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var bracket: ?usize = null;
    var i: usize = 0;
    while (i < s.len) {
        var end = i + 1;
        if (s[i] == '`' and i + 1 < s.len and s[i + 1] != '`') {
            if (std.mem.indexOfScalarPos(u8, s, i + 1, '`')) |close| {
                try out.print(gpa, "<code>{s}</code>", .{s[i + 1 .. close]});
                i = close + 1;
                continue;
            }
        } else if (std.mem.startsWith(u8, s[i..], "![")) {
            if (bracketLink(s, i + 2, .image)) |link| end = link.end;
        } else if (s[i] == '[') {
            if (bracket == null) bracket = i;
        } else if (s[i] == ']') {
            if (bracket) |open| {
                if (i > open + 1 and std.mem.startsWith(u8, s[i..], "](")) end = linkTargetEnd(s, i + 2) orelse end;
            }
            bracket = null;
        }
        try out.appendSlice(gpa, s[i..end]);
        i = end;
    }
    return out.items;
}

pub fn render(gpa: Allocator, text: []const u8) Allocator.Error![]const u8 {
    return strong(gpa, try links(gpa, try images(gpa, try code(gpa, try escape(gpa, text)))));
}
