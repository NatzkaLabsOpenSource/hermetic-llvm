"""Lays out a target's sysroot and Clang configuration file for use outside Bazel."""

load("//prebuilt:mtree.bzl", "add_directory_entries", "mtree_file_line")

def _sysroot_mtree_impl(ctx):
    sysroot = "sysroots/" + ctx.attr.triple

    cfg = ctx.actions.declare_file("{}/{}.cfg".format(ctx.label.name, ctx.attr.triple))
    ctx.actions.write(
        cfg,
        "\n".join(["--sysroot=<CFGDIR>/../" + sysroot] + ctx.attr.cfg_flags) + "\n",
    )

    content = ctx.actions.args()
    content.set_param_file_format("multiline")
    content.add(mtree_file_line("bin/{}.cfg".format(ctx.attr.triple), cfg.path))
    inputs = [depset([cfg])]
    for targets, dest in [
        (ctx.attr.includes, sysroot + "/usr/include"),
        (ctx.attr.cxx_includes, sysroot + "/usr/include/c++/v1"),
        (ctx.attr.libs, sysroot + "/usr/lib"),
        (ctx.attr.resource_dirs, ctx.attr.resource_dir),
    ]:
        for target in targets:
            inputs.append(add_directory_entries(content, target, dest))

    out = ctx.actions.declare_file(ctx.label.name + ".mtree")
    ctx.actions.write(out, content)

    return DefaultInfo(
        files = depset([out]),
        # tar takes its srcs' runfiles as inputs, which keeps them through transitions.
        runfiles = ctx.runfiles(transitive_files = depset(transitive = inputs)),
    )

sysroot_mtree = rule(
    implementation = _sysroot_mtree_impl,
    doc = """Writes mtree entries for a sysroot under sysroots/<triple> and a <triple>.cfg.

Clang loads bin/<triple>.cfg for --target=<triple> or a <triple>-clang executable
name, so the sysroot needs no flags from its users. Compiler runtimes go to the
resource directory.
""",
    attrs = {
        "cfg_flags": attr.string_list(
            doc = "Flags following --sysroot in the configuration file.",
        ),
        "cxx_includes": attr.label_list(
            doc = "Directories merged into usr/include/c++/v1.",
            allow_files = True,
        ),
        "includes": attr.label_list(
            doc = "Directories merged into usr/include.",
            allow_files = True,
        ),
        "libs": attr.label_list(
            doc = "Files and directories merged into usr/lib.",
            allow_files = True,
        ),
        "resource_dir": attr.string(
            doc = "Archive path of Clang's resource directory, lib/clang/<major>.",
            mandatory = True,
        ),
        "resource_dirs": attr.label_list(
            doc = "Directories merged into the resource directory.",
            allow_files = True,
        ),
        "triple": attr.string(
            doc = "Normalized target triple, as Clang names configuration files.",
            mandatory = True,
        ),
    },
)
