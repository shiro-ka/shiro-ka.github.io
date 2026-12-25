const std = @import("std");
const Allocator = std.mem.Allocator;
const unicode = @import("unicode.zig");

fn isNameChar(c: u8) bool {
    return (c >= 'a' and c <= 'z') or c == '-';
}

fn nameEnd(s: []const u8, from: usize) ?usize {
    var i = from;
    while (i < s.len and isNameChar(s[i])) i += 1;
    return if (i > from) i else null;
}

fn literal(s: []const u8, at: usize, word: []const u8) ?usize {
    if (at > s.len or !std.mem.startsWith(u8, s[at..], word)) return null;
    return at + word.len;
}

fn isLineStart(s: []const u8, i: usize) bool {
    return i == 0 or s[i - 1] == '\n';
}

pub fn attrNames(gpa: Allocator, s: []const u8) Allocator.Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var i: usize = 0;
    while (i < s.len) {
        if (literal(s, i, "data-suisou-")) |j| {
            if (nameEnd(s, j)) |end| {
                try out.append(gpa, s[j..end]);
                i = end;
                continue;
            }
        }
        i += 1;
    }
    return out.items;
}

pub const Assignment = struct {
    name: []const u8,
    raw: []const u8,
};

fn assignmentAt(s: []const u8, i: usize) ?struct { Assignment, usize } {
    var j = literal(s, i, "data-suisou") orelse return null;
    var name: []const u8 = "";
    if (j < s.len and s[j] == '-') {
        if (nameEnd(s, j + 1)) |end| {
            name = s[j + 1 .. end];
            j = end;
        }
    }
    j = unicode.skipSpace(s, j);
    if (j < s.len and s[j] == '~') j += 1;
    j = literal(s, j, "=") orelse return null;
    j = unicode.skipSpace(s, j);
    j = literal(s, j, "\"") orelse return null;
    const close = std.mem.indexOfScalarPos(u8, s, j, '"') orelse return null;
    return .{ .{ .name = name, .raw = s[j..close] }, close + 1 };
}

pub fn assignments(gpa: Allocator, s: []const u8) Allocator.Error![]const Assignment {
    var out: std.ArrayList(Assignment) = .empty;
    var i: usize = 0;
    while (i < s.len) {
        if (assignmentAt(s, i)) |m| {
            try out.append(gpa, m[0]);
            i = m[1];
        } else i += 1;
    }
    return out.items;
}

pub const LayoutRule = struct {
    value: []const u8,
    block: []const u8,
};

fn layoutRuleAt(s: []const u8, i: usize) ?struct { LayoutRule, usize } {
    const j = literal(s, i, "[data-suisou-layout~=\"") orelse return null;
    const quote = std.mem.indexOfScalarPos(u8, s, j, '"') orelse return null;
    if (quote == j) return null;
    var k = literal(s, quote, "\"]") orelse return null;
    k = unicode.skipSpace(s, k);
    k = literal(s, k, "{") orelse return null;
    const close = std.mem.indexOfScalarPos(u8, s, k, '}') orelse return null;
    return .{ .{ .value = s[j..quote], .block = s[k..close] }, close + 1 };
}

pub fn layoutRules(gpa: Allocator, s: []const u8) Allocator.Error![]const LayoutRule {
    var out: std.ArrayList(LayoutRule) = .empty;
    var i: usize = 0;
    while (i < s.len) {
        if (layoutRuleAt(s, i)) |m| {
            try out.append(gpa, m[0]);
            i = m[1];
        } else i += 1;
    }
    return out.items;
}

pub const Selector = struct {
    name: []const u8,
    value: []const u8,
};

fn selectorAt(s: []const u8, i: usize) ?struct { Selector, usize } {
    const j = literal(s, i, "[data-suisou-") orelse return null;
    const name_end = nameEnd(s, j) orelse return null;
    const v = literal(s, name_end, "~=\"") orelse return null;
    const value_end = nameEnd(s, v) orelse return null;
    const end = literal(s, value_end, "\"]") orelse return null;
    return .{ .{ .name = s[j..name_end], .value = s[v..value_end] }, end };
}

fn ruleStart(s: []const u8, from: usize, opens: []const u8) ?usize {
    const k = unicode.skipSpace(s, from);
    if (k < s.len and std.mem.indexOfScalar(u8, opens, s[k]) != null) return k + 1;
    return null;
}

fn singleAt(s: []const u8, i: usize) ?struct { Selector, usize } {
    const m = selectorAt(s, i) orelse return null;
    const end = ruleStart(s, m[1], "{") orelse return null;
    return .{ m[0], end };
}

fn pairAt(s: []const u8, i: usize) ?struct { Selector, usize } {
    const first = selectorAt(s, i) orelse return null;
    var j = literal(s, first[1], "[data-suisou-") orelse return null;
    j = literal(s, j, first[0].name) orelse return null;
    j = literal(s, j, "~=\"") orelse return null;
    const value_end = nameEnd(s, j) orelse return null;
    const after = literal(s, value_end, "\"]") orelse return null;
    const end = ruleStart(s, after, "{,") orelse return null;
    return .{ .{ .name = first[0].name, .value = s[j..value_end] }, end };
}

fn isListAt(s: []const u8, i: usize) ?struct { Selector, usize } {
    const first = selectorAt(s, i) orelse return null;
    const j = literal(s, first[1], ":is(") orelse return null;
    const close = std.mem.indexOfScalarPos(u8, s, j, ')') orelse return null;
    const end = ruleStart(s, close + 1, "{,") orelse return null;
    return .{ .{ .name = first[0].name, .value = s[j..close] }, end };
}

const Matcher = fn ([]const u8, usize) ?struct { Selector, usize };

fn findAll(gpa: Allocator, s: []const u8, comptime matcher: Matcher, comptime line_start: bool) Allocator.Error![]const Selector {
    var out: std.ArrayList(Selector) = .empty;
    var i: usize = 0;
    while (i < s.len) {
        if (!line_start or isLineStart(s, i)) {
            if (matcher(s, i)) |m| {
                try out.append(gpa, m[0]);
                i = m[1];
                continue;
            }
        }
        i += 1;
    }
    return out.items;
}

pub fn singles(gpa: Allocator, s: []const u8) Allocator.Error![]const Selector {
    return findAll(gpa, s, singleAt, true);
}

pub fn pairs(gpa: Allocator, s: []const u8) Allocator.Error![]const Selector {
    return findAll(gpa, s, pairAt, true);
}

pub fn isLists(gpa: Allocator, s: []const u8) Allocator.Error![]const Selector {
    return findAll(gpa, s, isListAt, true);
}

pub fn selectors(gpa: Allocator, s: []const u8) Allocator.Error![]const Selector {
    return findAll(gpa, s, selectorAt, false);
}
