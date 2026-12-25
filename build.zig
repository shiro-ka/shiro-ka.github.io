const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const root = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    });
    root.addAnonymousImport("vocab.json", .{ .root_source_file = b.path("vocab.json") });
    const exe = b.addExecutable(.{ .name = "build", .root_module = root });
    b.installArtifact(exe);

    const run = b.addRunArtifact(exe);
    run.addPassthruArgs();
    b.step("run", "Build the site").dependOn(&run.step);

    const gen_vocab = b.addExecutable(.{
        .name = "gen_vocab",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/gen_vocab.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const vocab = b.addRunArtifact(gen_vocab);
    vocab.addDirectoryArg(b.path("."));
    vocab.addPassthruArgs();
    b.step("vocab", "Rebuild vocab.json from Suisou").dependOn(&vocab.step);
}
