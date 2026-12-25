const std = @import("std");
const Allocator = std.mem.Allocator;
const path = @import("path.zig");
const home = @import("home.zig");
const scan = @import("vocab_scan.zig");
const json_text = @import("json_text.zig");
const Files = @import("files.zig").Files;
const Problem = @import("problem.zig").Problem;
const Error = @import("problem.zig").Error;

fn run(gpa: Allocator, problem: *Problem, io: std.Io, environ: *const std.process.Environ.Map, args: []const [:0]const u8, stdout: *std.ArrayList(u8)) Error!?[]const u8 {
    const files: Files = .{ .io = io, .gpa = gpa };
    const root = if (args.len > 2)
        try home.expandUser(gpa, problem, io, environ, args[2])
    else
        try path.join(gpa, try home.expandUser(gpa, problem, io, environ, "~"), "dev/Suisou");

    const vocab = try scan.scan(gpa, problem, files, root) orelse
        return try std.fmt.allocPrint(gpa, "Suisou の css が見つからない: {s}", .{root});

    const repo = std.Io.Dir.cwd().realPathFileAlloc(io, args[1], gpa) catch return problem.crash("OSError");
    const out = try path.join(gpa, repo, "vocab.json");
    try files.write(problem, out, try json_text.vocab(gpa, vocab));

    var ambiguous: std.ArrayList([]const u8) = .empty;
    for (vocab.values) |v| if (v.items.len > 1) try ambiguous.append(gpa, v.key);
    try stdout.print(gpa, "属性 {d} 個 / 値 {d} 個 → {s}\n", .{ vocab.attrs.len, vocab.values.len, out });
    try stdout.print(gpa, "html に付く属性: {s}\n", .{try std.mem.join(gpa, " ", vocab.root_attrs)});
    try stdout.print(gpa, "ぶつかる値 {d} 個: {s}\n", .{ ambiguous.items.len, try std.mem.join(gpa, " ", ambiguous.items) });
    try stdout.print(gpa, "自前 grid と同居できない語: {s}\n", .{try std.mem.join(gpa, " ", vocab.layout_modes)});
    for (vocab.palette) |entry| {
        var joined: std.ArrayList([]const u8) = .empty;
        for (entry.groups) |g| try joined.append(gpa, try std.mem.join(gpa, "/", g));
        try stdout.print(gpa, "@palette の {s}: {s}\n", .{ entry.name, try std.mem.join(gpa, " × ", joined.items) });
    }
    return null;
}

pub fn main(init: std.process.Init) !u8 {
    const io = init.io;
    const gpa = init.arena.allocator();
    const args = try init.minimal.args.toSlice(gpa);
    var stdout: std.ArrayList(u8) = .empty;
    var stderr: std.ArrayList(u8) = .empty;
    var problem: Problem = .{ .gpa = gpa };
    const code: u8 = blk: {
        if (args.len < 2) {
            try stderr.appendSlice(gpa, "usage: gen_vocab REPO [SUISOU]\n");
            break :blk 2;
        }
        const stopped = run(gpa, &problem, io, init.environ_map, args, &stdout) catch |err| switch (err) {
            error.BuildFailed, error.Crashed => {
                try stderr.print(gpa, "内部のエラー: {s}\n", .{problem.message});
                break :blk 1;
            },
            error.OutOfMemory => return err,
        };
        if (stopped) |message| {
            try stderr.print(gpa, "{s}\n", .{message});
            break :blk 1;
        }
        break :blk 0;
    };
    try std.Io.File.stdout().writeStreamingAll(io, stdout.items);
    try std.Io.File.stderr().writeStreamingAll(io, stderr.items);
    return code;
}
