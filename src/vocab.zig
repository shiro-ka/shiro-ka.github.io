const std = @import("std");
const Allocator = std.mem.Allocator;
const unicode = @import("unicode.zig");
const lists = @import("lists.zig");
const Problem = @import("problem.zig").Problem;
const Error = @import("problem.zig").Error;

pub const Value = struct {
    word: []const u8,
    owners: []const []const u8,
};

pub const Palette = struct {
    attr: []const u8,
    groups: []const []const []const u8,
};

pub const Resolved = struct {
    key: []const u8,
    value: ?[]const u8,
};

pub const Vocab = struct {
    gpa: Allocator,
    attrs: []const []const u8,
    palette: []const Palette,
    modes: []const []const u8,
    values: []const Value,

    pub fn load(gpa: Allocator, json: []const u8) !Vocab {
        const data = try std.json.parseFromSliceLeaky(std.json.Value, gpa, json, .{});
        const top = data.object;
        var palette: std.ArrayList(Palette) = .empty;
        var it = top.get("palette").?.object.iterator();
        while (it.next()) |entry| {
            var groups: std.ArrayList([]const []const u8) = .empty;
            for (entry.value_ptr.array.items) |group| try groups.append(gpa, try strings(gpa, group));
            try palette.append(gpa, .{ .attr = entry.key_ptr.*, .groups = groups.items });
        }
        var values: std.ArrayList(Value) = .empty;
        var vit = top.get("values").?.object.iterator();
        while (vit.next()) |entry| {
            try values.append(gpa, .{ .word = entry.key_ptr.*, .owners = try strings(gpa, entry.value_ptr.*) });
        }
        const modes = if (top.get("layout_modes")) |m| try strings(gpa, m) else &.{};
        return .{
            .gpa = gpa,
            .attrs = try strings(gpa, top.get("attrs").?),
            .palette = palette.items,
            .modes = modes,
            .values = values.items,
        };
    }

    fn strings(gpa: Allocator, value: std.json.Value) ![]const []const u8 {
        var out: std.ArrayList([]const u8) = .empty;
        for (value.array.items) |item| try out.append(gpa, item.string);
        return out.items;
    }

    pub fn owners(self: *const Vocab, word: []const u8) ?[]const []const u8 {
        for (self.values) |v| {
            if (std.mem.eql(u8, v.word, word)) return v.owners;
        }
        return null;
    }

    pub fn isValue(self: *const Vocab, word: []const u8) bool {
        return self.owners(word) != null;
    }

    pub fn isAttr(self: *const Vocab, word: []const u8) bool {
        return lists.contains(self.attrs, word);
    }

    pub fn isMode(self: *const Vocab, word: []const u8) bool {
        return lists.contains(self.modes, word);
    }

    fn valuesOf(self: *const Vocab, attr: []const u8) Allocator.Error!?[]const []const u8 {
        var out: std.ArrayList([]const u8) = .empty;
        var found = false;
        for (self.values) |v| {
            for (v.owners) |owner| {
                if (!std.mem.eql(u8, owner, attr)) continue;
                found = true;
                try out.append(self.gpa, v.word);
            }
        }
        return if (found) out.items else null;
    }

    pub fn resolve(self: *const Vocab, problem: *Problem, word: []const u8, where: []const u8) Error!Resolved {
        const gpa = self.gpa;
        if (self.owners(word)) |found| {
            if (found.len == 1) {
                const key = if (found[0].len == 0) "data-suisou" else try std.mem.concat(gpa, u8, &.{ "data-suisou-", found[0] });
                return .{ .key = key, .value = word };
            }
            if (found.len > 1) {
                if (lists.contains(found, "")) {
                    var named: std.ArrayList([]const u8) = .empty;
                    for (found) |o| {
                        if (o.len > 0) try named.append(gpa, try std.mem.concat(gpa, u8, &.{ "data-suisou-", o }));
                    }
                    return problem.fail("{s}: `{s}` がどの属性の値か決まらない。data-suisou と {s} の両方にあり、data-suisou のほうを指す書き方はまだ無い", .{ where, word, try lists.join(gpa, named.items, " / ") });
                }
                var choices: std.ArrayList([]const u8) = .empty;
                for (found) |o| try choices.append(gpa, try std.mem.concat(gpa, u8, &.{ o, ":", word }));
                return problem.fail("{s}: `{s}` がどの属性の値か決まらない。属する先を書く … {s}", .{ where, word, try lists.join(gpa, choices.items, " / ") });
            }
        }
        if (self.isAttr(word)) {
            return .{ .key = try std.mem.concat(gpa, u8, &.{ "data-suisou-", word }), .value = null };
        }
        const head = unicode.prefix(word, 2);
        var near: std.ArrayList([]const u8) = .empty;
        for (self.values) |v| {
            if (near.items.len == 4) break;
            if (std.mem.startsWith(u8, v.word, head)) try near.append(gpa, v.word);
        }
        if (near.items.len == 0) return problem.fail("{s}: `{s}` は Suisou の語彙に無い", .{ where, word });
        return problem.fail("{s}: `{s}` は Suisou の語彙に無い（近い語: {s}）", .{ where, word, try lists.join(gpa, near.items, " ") });
    }

    pub fn qualified(self: *const Vocab, problem: *Problem, group: []const u8, value: []const u8, where: []const u8) Error![]const u8 {
        const gpa = self.gpa;
        if (!self.isAttr(group)) {
            const head = unicode.prefix(group, 3);
            var near: std.ArrayList([]const u8) = .empty;
            for (self.attrs) |a| {
                if (std.mem.startsWith(u8, a, head) and !lists.contains(near.items, a)) try near.append(gpa, a);
            }
            const picked = try lists.sorted(gpa, near.items);
            const shown = picked[0..@min(picked.len, 4)];
            if (shown.len == 0) return problem.fail("{s}: `{s}:` という属性は Suisou に無い", .{ where, group });
            return problem.fail("{s}: `{s}:` という属性は Suisou に無い（近い属性: {s}）", .{ where, group, try lists.join(gpa, shown, " ") });
        }
        const allowed = (try self.valuesOf(group)) orelse
            return problem.fail("{s}: `{s}` は値を取らない属性。`{s}` と裸で書く", .{ where, group, group });
        if (!lists.contains(allowed, value)) {
            return problem.fail("{s}: `{s}` に `{s}` という値は無い。取れるのは … {s}", .{ where, group, value, try lists.join(gpa, try lists.sorted(gpa, allowed), " ") });
        }
        return std.mem.concat(gpa, u8, &.{ "data-suisou-", group });
    }
};
