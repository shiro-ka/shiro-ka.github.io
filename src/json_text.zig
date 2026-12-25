const std = @import("std");
const Allocator = std.mem.Allocator;
const Vocab = @import("vocab_scan.zig").Vocab;

const Writer = struct {
    gpa: Allocator,
    out: std.ArrayList(u8) = .empty,

    fn raw(self: *Writer, s: []const u8) Allocator.Error!void {
        try self.out.appendSlice(self.gpa, s);
    }

    fn newline(self: *Writer, level: usize) Allocator.Error!void {
        try self.out.append(self.gpa, '\n');
        try self.out.appendNTimes(self.gpa, ' ', level * 2);
    }

    fn string(self: *Writer, s: []const u8) Allocator.Error!void {
        try self.out.append(self.gpa, '"');
        for (s) |c| {
            switch (c) {
                '"' => try self.raw("\\\""),
                '\\' => try self.raw("\\\\"),
                '\n' => try self.raw("\\n"),
                '\r' => try self.raw("\\r"),
                '\t' => try self.raw("\\t"),
                0x08 => try self.raw("\\b"),
                0x0C => try self.raw("\\f"),
                0x00...0x07, 0x0B, 0x0E...0x1F => try self.out.print(self.gpa, "\\u{x:0>4}", .{c}),
                else => try self.out.append(self.gpa, c),
            }
        }
        try self.out.append(self.gpa, '"');
    }

    fn strings(self: *Writer, items: []const []const u8, level: usize) Allocator.Error!void {
        if (items.len == 0) return self.raw("[]");
        try self.raw("[");
        for (items, 0..) |item, i| {
            if (i > 0) try self.raw(",");
            try self.newline(level + 1);
            try self.string(item);
        }
        try self.newline(level);
        try self.raw("]");
    }

    fn key(self: *Writer, name: []const u8, first: bool, level: usize) Allocator.Error!void {
        if (!first) try self.raw(",");
        try self.newline(level);
        try self.string(name);
        try self.raw(": ");
    }
};

pub fn vocab(gpa: Allocator, v: Vocab) Allocator.Error![]const u8 {
    var w: Writer = .{ .gpa = gpa };
    try w.raw("{");
    try w.key("source", true, 1);
    try w.string(v.source);
    try w.key("files", false, 1);
    try w.strings(v.files, 1);
    try w.key("attrs", false, 1);
    try w.strings(v.attrs, 1);
    try w.key("root_attrs", false, 1);
    try w.strings(v.root_attrs, 1);
    try w.key("palette", false, 1);
    if (v.palette.len == 0) {
        try w.raw("{}");
    } else {
        try w.raw("{");
        for (v.palette, 0..) |entry, i| {
            try w.key(entry.name, i == 0, 2);
            if (entry.groups.len == 0) {
                try w.raw("[]");
                continue;
            }
            try w.raw("[");
            for (entry.groups, 0..) |group, j| {
                if (j > 0) try w.raw(",");
                try w.newline(3);
                try w.strings(group, 3);
            }
            try w.newline(2);
            try w.raw("]");
        }
        try w.newline(1);
        try w.raw("}");
    }
    try w.key("layout_modes", false, 1);
    try w.strings(v.layout_modes, 1);
    try w.key("values", false, 1);
    if (v.values.len == 0) {
        try w.raw("{}");
    } else {
        try w.raw("{");
        for (v.values, 0..) |entry, i| {
            try w.key(entry.key, i == 0, 2);
            try w.strings(entry.items, 2);
        }
        try w.newline(1);
        try w.raw("}");
    }
    try w.newline(0);
    try w.raw("}\n");
    return w.out.items;
}
