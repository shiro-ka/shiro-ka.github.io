const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Char = struct {
    code: u21,
    len: usize,
};

pub fn at(s: []const u8, i: usize) Char {
    const len = std.unicode.utf8ByteSequenceLength(s[i]) catch unreachable;
    const code = std.unicode.utf8Decode(s[i .. i + len]) catch unreachable;
    return .{ .code = code, .len = len };
}

pub fn before(s: []const u8, end: usize) Char {
    var i = end - 1;
    while (s[i] & 0xC0 == 0x80) i -= 1;
    return at(s, i);
}

pub fn isSpace(c: u21) bool {
    return switch (c) {
        0x09...0x0D, 0x1C...0x20, 0x85, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000 => true,
        else => false,
    };
}

pub fn isLineBreak(c: u21) bool {
    return switch (c) {
        0x0A...0x0D, 0x1C...0x1E, 0x85, 0x2028, 0x2029 => true,
        else => false,
    };
}

const decimal_ranges = [_][2]u21{
    .{ 0x30, 0x39 },     .{ 0x660, 0x669 },   .{ 0x6F0, 0x6F9 },   .{ 0x7C0, 0x7C9 },   .{ 0x966, 0x96F },
    .{ 0x9E6, 0x9EF },   .{ 0xA66, 0xA6F },   .{ 0xAE6, 0xAEF },   .{ 0xB66, 0xB6F },   .{ 0xBE6, 0xBEF },
    .{ 0xC66, 0xC6F },   .{ 0xCE6, 0xCEF },   .{ 0xD66, 0xD6F },   .{ 0xDE6, 0xDEF },   .{ 0xE50, 0xE59 },
    .{ 0xED0, 0xED9 },   .{ 0xF20, 0xF29 },   .{ 0x1040, 0x1049 }, .{ 0x1090, 0x1099 }, .{ 0x17E0, 0x17E9 },
    .{ 0x1810, 0x1819 }, .{ 0x1946, 0x194F }, .{ 0x19D0, 0x19D9 }, .{ 0x1A80, 0x1A89 }, .{ 0x1A90, 0x1A99 },
    .{ 0x1B50, 0x1B59 }, .{ 0x1BB0, 0x1BB9 }, .{ 0x1C40, 0x1C49 }, .{ 0x1C50, 0x1C59 }, .{ 0xA620, 0xA629 },
    .{ 0xA8D0, 0xA8D9 }, .{ 0xA900, 0xA909 }, .{ 0xA9D0, 0xA9D9 }, .{ 0xA9F0, 0xA9F9 }, .{ 0xAA50, 0xAA59 },
    .{ 0xABF0, 0xABF9 }, .{ 0xFF10, 0xFF19 }, .{ 0x104A0, 0x104A9 }, .{ 0x10D30, 0x10D39 }, .{ 0x11066, 0x1106F },
    .{ 0x110F0, 0x110F9 }, .{ 0x11136, 0x1113F }, .{ 0x111D0, 0x111D9 }, .{ 0x112F0, 0x112F9 }, .{ 0x11450, 0x11459 },
    .{ 0x114D0, 0x114D9 }, .{ 0x11650, 0x11659 }, .{ 0x116C0, 0x116C9 }, .{ 0x11730, 0x11739 }, .{ 0x118E0, 0x118E9 },
    .{ 0x11950, 0x11959 }, .{ 0x11C50, 0x11C59 }, .{ 0x11D50, 0x11D59 }, .{ 0x11DA0, 0x11DA9 }, .{ 0x11F50, 0x11F59 },
    .{ 0x16A60, 0x16A69 }, .{ 0x16AC0, 0x16AC9 }, .{ 0x16B50, 0x16B59 }, .{ 0x1D7CE, 0x1D7FF }, .{ 0x1E140, 0x1E149 },
    .{ 0x1E2F0, 0x1E2F9 }, .{ 0x1E4F0, 0x1E4F9 }, .{ 0x1E950, 0x1E959 }, .{ 0x1FBF0, 0x1FBF9 },
};

pub fn isDecimal(c: u21) bool {
    for (decimal_ranges) |r| {
        if (c < r[0]) return false;
        if (c <= r[1]) return true;
    }
    return false;
}

pub fn skipSpace(s: []const u8, from: usize) usize {
    var i = from;
    while (i < s.len) {
        const c = at(s, i);
        if (!isSpace(c.code)) break;
        i += c.len;
    }
    return i;
}

pub fn skipNonSpace(s: []const u8, from: usize) usize {
    var i = from;
    while (i < s.len) {
        const c = at(s, i);
        if (isSpace(c.code)) break;
        i += c.len;
    }
    return i;
}

pub fn stripStart(s: []const u8) []const u8 {
    return s[skipSpace(s, 0)..];
}

pub fn stripEnd(s: []const u8) []const u8 {
    var end = s.len;
    while (end > 0) {
        const c = before(s, end);
        if (!isSpace(c.code)) break;
        end -= c.len;
    }
    return s[0..end];
}

pub fn strip(s: []const u8) []const u8 {
    return stripEnd(stripStart(s));
}

pub fn words(gpa: Allocator, s: []const u8) Allocator.Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var i = skipSpace(s, 0);
    while (i < s.len) {
        const end = skipNonSpace(s, i);
        try out.append(gpa, s[i..end]);
        i = skipSpace(s, end);
    }
    return out.items;
}

pub const FirstWord = struct {
    word: ?[]const u8,
    rest: ?[]const u8,
};

pub fn firstWord(s: []const u8) FirstWord {
    const start = skipSpace(s, 0);
    if (start == s.len) return .{ .word = null, .rest = null };
    const end = skipNonSpace(s, start);
    const after = skipSpace(s, end);
    if (after == s.len) return .{ .word = s[start..end], .rest = null };
    return .{ .word = s[start..end], .rest = s[after..] };
}

pub fn lines(gpa: Allocator, s: []const u8) Allocator.Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var start: usize = 0;
    var i: usize = 0;
    while (i < s.len) {
        const c = at(s, i);
        if (!isLineBreak(c.code)) {
            i += c.len;
            continue;
        }
        try out.append(gpa, s[start..i]);
        i += c.len;
        if (c.code == '\r' and i < s.len and s[i] == '\n') i += 1;
        start = i;
    }
    if (start < s.len) try out.append(gpa, s[start..]);
    return out.items;
}

pub fn prefix(s: []const u8, count: usize) []const u8 {
    var i: usize = 0;
    var n: usize = 0;
    while (i < s.len and n < count) : (n += 1) i += at(s, i).len;
    return s[0..i];
}

pub fn universalNewlines(gpa: Allocator, s: []const u8) Allocator.Error![]const u8 {
    if (std.mem.indexOfScalar(u8, s, '\r') == null) return s;
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        if (s[i] != '\r') {
            try out.append(gpa, s[i]);
            continue;
        }
        try out.append(gpa, '\n');
        if (i + 1 < s.len and s[i + 1] == '\n') i += 1;
    }
    return out.items;
}
