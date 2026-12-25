const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Attr = struct {
    key: []const u8,
    value: ?[]const u8,
};

pub const Attrs = struct {
    items: std.ArrayList(Attr) = .empty,

    fn find(self: *const Attrs, key: []const u8) ?usize {
        for (self.items.items, 0..) |attr, i| {
            if (std.mem.eql(u8, attr.key, key)) return i;
        }
        return null;
    }

    pub fn has(self: *const Attrs, key: []const u8) bool {
        return self.find(key) != null;
    }

    pub fn get(self: *const Attrs, key: []const u8) ?[]const u8 {
        const i = self.find(key) orelse return null;
        return self.items.items[i].value;
    }

    pub fn set(self: *Attrs, gpa: Allocator, key: []const u8, value: ?[]const u8) Allocator.Error!void {
        if (self.find(key)) |i| {
            self.items.items[i].value = value;
        } else {
            try self.items.append(gpa, .{ .key = key, .value = value });
        }
    }

    pub fn add(self: *Attrs, gpa: Allocator, key: []const u8, value: ?[]const u8) Allocator.Error!void {
        const i = self.find(key) orelse return self.items.append(gpa, .{ .key = key, .value = value });
        const new = value orelse return;
        const have = self.items.items[i].value;
        if (have != null and have.?.len > 0) {
            self.items.items[i].value = try std.mem.concat(gpa, u8, &.{ have.?, " ", new });
        } else {
            self.items.items[i].value = new;
        }
    }

    pub fn clone(self: *const Attrs, gpa: Allocator) Allocator.Error!Attrs {
        var copy: Attrs = .{};
        try copy.items.appendSlice(gpa, self.items.items);
        return copy;
    }
};

pub const Grid = struct {
    cols: []const u8,
    rows: []const u8,
};

pub const Child = union(enum) {
    text: []const u8,
    node: *Node,
    slot,
};

pub const Node = struct {
    tag: ?[]const u8,
    attrs: Attrs = .{},
    children: std.ArrayList(Child) = .empty,
    name: ?[]const u8 = null,
    grid: ?Grid = null,
    areas: std.ArrayList([]const []const u8) = .empty,
    line: usize = 0,

    pub fn create(gpa: Allocator, tag: ?[]const u8) Allocator.Error!*Node {
        const node = try gpa.create(Node);
        node.* = .{ .tag = tag };
        return node;
    }

    pub fn ident(self: *const Node) []const u8 {
        if (self.name) |name| {
            if (name.len > 0) return name;
        }
        return self.tag orelse "?";
    }

    pub fn hasSlot(self: *const Node) bool {
        for (self.children.items) |child| {
            if (child == .slot) return true;
        }
        return false;
    }
};
