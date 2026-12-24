// =============================================================================
//  build.zig - Build script for LingoFuse-zigAgent.
// -----------------------------------------------------------------------------
//  Targets:
//      zig build          - builds zig-out/bin/z_agenthub_probe.exe
//      zig build test     - runs the Zig-native unit test suite
//
//  Requires Zig 0.17.0 and the LingoFuse runtime DLL on PATH at run time.
// =============================================================================
const std = @import("std");

fn addNativeSources(
    b: *std.Build,
    mod: *std.Build.Module,
) void {
    mod.addIncludePath(b.path("c"));
    mod.addCSourceFile(.{
        .file = b.path("c/LingoFuse.c"),
        .flags = &.{},
    });
    mod.addCSourceFile(.{
        .file = b.path("c/lf_json.cpp"),
        .flags = &.{"-std=c++17"},
    });
    mod.link_libc = true;
    mod.link_libcpp = true;
}

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // Vendored LingoFuse Zig binding (upstream src/ + c/).
    const lingofuse_mod = b.addModule("lingofuse", .{
        .root_source_file = b.path("src/lingofuse.zig"),
        .target = target,
        .optimize = optimize,
    });
    addNativeSources(b, lingofuse_mod);

    // Z-AgentHub client module.
    const z_agenthub_mod = b.addModule("z_agenthub", .{
        .root_source_file = b.path("src/z_agenthub.zig"),
        .target = target,
        .optimize = optimize,
    });
    z_agenthub_mod.addImport("lingofuse", lingofuse_mod);
    addNativeSources(b, z_agenthub_mod);

    // Interoperability probe executable.
    const probe_mod = b.createModule(.{
        .root_source_file = b.path("src/z_agenthub_probe.zig"),
        .target = target,
        .optimize = optimize,
    });
    probe_mod.addImport("z_agenthub", z_agenthub_mod);
    probe_mod.addImport("lingofuse", lingofuse_mod);
    addNativeSources(b, probe_mod);

    const probe_exe = b.addExecutable(.{
        .name = "z_agenthub_probe",
        .root_module = probe_mod,
    });
    b.installArtifact(probe_exe);
    b.default_step.dependOn(&probe_exe.step);

    // Unit test suite (FakeTransport, no runtime DLL required).
    const test_mod = b.createModule(.{
        .root_source_file = b.path("test/runtests.zig"),
        .target = target,
        .optimize = optimize,
    });
    test_mod.addImport("z_agenthub", z_agenthub_mod);
    test_mod.addImport("lingofuse", lingofuse_mod);
    addNativeSources(b, test_mod);

    const tests = b.addTest(.{ .root_module = test_mod });
    const run_tests = b.addRunArtifact(tests);
    const test_step = b.step("test", "Run the Zig unit test suite");
    test_step.dependOn(&run_tests.step);
}