const std = @import("std");
const Allocator = std.mem.Allocator;
const unicode = @import("unicode.zig");
const path = @import("path.zig");
const lists = @import("lists.zig");
const css = @import("suisou_css.zig");
const Files = @import("files.zig").Files;
const Problem = @import("problem.zig").Problem;
const Error = @import("problem.zig").Error;

const Set = std.StringArrayHashMapUnmanaged(void);

pub const Named = struct {
    key: []const u8,
    items: []const []const u8,
};

pub const PaletteEntry = struct {
    name: []const u8,
    groups: []const []const []const u8,
};

pub const Vocab = struct {
    source: []const u8,
    files: []const []const u8,
    attrs: []const []const u8,
    root_attrs: []const []const u8,
    palette: []const PaletteEntry,
    layout_modes: []const []const u8,
    values: []const Named,
};

fn add(gpa: Allocator, set: *Set, word: []const u8) Allocator.Error!void {
    try set.put(gpa, word, {});
}

fn sortedKeys(gpa: Allocator, set: Set) Allocator.Error![]const []const u8 {
    return lists.sorted(gpa, set.keys());
}

const Groups = struct { single: Set = .empty, combined: Set = .empty };

fn groupOf(gpa: Allocator, groups: *std.StringArrayHashMapUnmanaged(Groups), name: []const u8) Allocator.Error!*Groups {
    const r = try groups.getOrPut(gpa, name);
    if (!r.found_existing) r.value_ptr.* = .{};
    return r.value_ptr;
}

const Names = struct { name: []const u8 };
const Palette = struct { themes: []const Names, accents: []const Names };

fn readPalette(gpa: Allocator, problem: *Problem, text: []const u8) Error!Palette {
    const start = std.mem.indexOfScalar(u8, text, '{') orelse return problem.crash("suisou.data.js");
    const end = std.mem.lastIndexOfScalar(u8, text, '}') orelse return problem.crash("suisou.data.js");
    if (end < start) return problem.crash("suisou.data.js");
    return std.json.parseFromSliceLeaky(Palette, gpa, text[start .. end + 1], .{ .ignore_unknown_fields = true }) catch
        return problem.crash("suisou.data.js");
}

fn addValue(gpa: Allocator, values: *std.StringArrayHashMapUnmanaged(Set), value: []const u8, attr: []const u8) Allocator.Error!void {
    const r = try values.getOrPut(gpa, value);
    if (!r.found_existing) r.value_ptr.* = .empty;
    try add(gpa, r.value_ptr, attr);
}

pub fn scan(gpa: Allocator, problem: *Problem, files: Files, root: []const u8) Error!?Vocab {
    const ui = try path.join(gpa, root, "pages/ui");
    const palette = try path.join(gpa, root, "pages/palette.css");
    var file_paths: std.ArrayList([]const u8) = .empty;
    for (try files.namesEndingWith(problem, ui, ".css")) |n| try file_paths.append(gpa, try path.join(gpa, ui, n));
    const has_palette = try files.exists(problem, palette);
    if (has_palette) try file_paths.append(gpa, palette);
    if (file_paths.items.len == 0) return null;

    var attrs: Set = .empty;
    var root_attrs: Set = .empty;
    var values: std.StringArrayHashMapUnmanaged(Set) = .empty;

    for (file_paths.items) |f| {
        const text = try files.readText(problem, f);
        const is_palette = std.mem.eql(u8, path.name(f), "palette.css");
        for (try css.attrNames(gpa, text)) |name| {
            try add(gpa, &attrs, name);
            if (is_palette) try add(gpa, &root_attrs, name);
        }
        for (try css.assignments(gpa, text)) |a| {
            for (try unicode.words(gpa, a.raw)) |v| {
                if (std.mem.eql(u8, v, "…")) continue;
                try addValue(gpa, &values, v, a.name);
            }
        }
    }

    var modes: Set = .empty;
    const layout = try path.join(gpa, ui, "layout.css");
    if (try files.exists(problem, layout)) {
        for (try css.layoutRules(gpa, try files.readText(problem, layout))) |rule| {
            if (std.mem.indexOf(u8, rule.block, "display:") != null or std.mem.indexOf(u8, rule.block, "flex-direction:") != null) {
                try add(gpa, &modes, rule.value);
            }
        }
    }

    var groups: std.StringArrayHashMapUnmanaged(Groups) = .empty;
    if (has_palette) {
        const text = try files.readText(problem, palette);
        for (try css.singles(gpa, text)) |m| try add(gpa, &(try groupOf(gpa, &groups, m.name)).single, m.value);
        for (try css.pairs(gpa, text)) |m| try add(gpa, &(try groupOf(gpa, &groups, m.name)).combined, m.value);
        for (try css.isLists(gpa, text)) |m| {
            for (try css.selectors(gpa, m.value)) |inner| {
                if (std.mem.eql(u8, inner.name, m.name)) try add(gpa, &(try groupOf(gpa, &groups, m.name)).combined, inner.value);
            }
        }
    }

    const names = try path.join(gpa, root, "pages/suisou.data.js");
    const has_names = try files.exists(problem, names);
    if (has_names) {
        const known = try readPalette(gpa, problem, try files.readText(problem, names));
        const theme = try groupOf(gpa, &groups, "theme");
        for (known.themes) |t| {
            try add(gpa, &theme.single, t.name);
            try addValue(gpa, &values, t.name, "theme");
        }
        for (known.accents) |a| {
            try add(gpa, &theme.combined, a.name);
            try addValue(gpa, &values, a.name, "theme");
        }
    }

    var palette_out: std.ArrayList(PaletteEntry) = .empty;
    for (try lists.sorted(gpa, groups.keys())) |name| {
        const g = groups.get(name).?;
        var kept: std.ArrayList([]const []const u8) = .empty;
        if (g.single.count() > 0) try kept.append(gpa, try sortedKeys(gpa, g.single));
        if (g.combined.count() > 0) try kept.append(gpa, try sortedKeys(gpa, g.combined));
        try palette_out.append(gpa, .{ .name = name, .groups = kept.items });
    }

    var values_out: std.ArrayList(Named) = .empty;
    for (try lists.sorted(gpa, values.keys())) |v| {
        try values_out.append(gpa, .{ .key = v, .items = try sortedKeys(gpa, values.get(v).?) });
    }

    var file_names: std.ArrayList([]const u8) = .empty;
    for (file_paths.items) |f| try file_names.append(gpa, path.name(f));
    if (has_names) try file_names.append(gpa, path.name(names));

    return .{
        .source = root,
        .files = file_names.items,
        .attrs = try sortedKeys(gpa, attrs),
        .root_attrs = try sortedKeys(gpa, root_attrs),
        .palette = palette_out.items,
        .layout_modes = try sortedKeys(gpa, modes),
        .values = values_out.items,
    };
}
