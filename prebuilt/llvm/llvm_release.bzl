load("@llvm-project//:vars.bzl", "LLVM_VERSION_MAJOR")
load("@tar.bzl", "mtree_mutate", "mtree_spec", "tar")
load("//platforms:common.bzl", "SUPPORTED_EXECS")
load("//prebuilt:mtree.bzl", "directory_mtree", "mtree")
load("//tools:defs.bzl", "TOOLCHAIN_BINARIES")

def _prebuilt_select(target, exe_suffix = False):
    """Selects a target of the published LLVM installation for the host platform."""
    return select({
        "//platforms/config:{}_{}".format(os, cpu): Label("@llvm-toolchain-minimal-{}-{}//:{}{}".format(
            "darwin" if os == "macos" else os,
            "amd64" if cpu == "x86_64" else "arm64",
            target,
            ".exe" if exe_suffix and os == "windows" else "",
        ))
        for os, cpu in SUPPORTED_EXECS
    })

def llvm_release(
        name,
        bin_suffix = "",
        target_compatible_with = [],
        prebuilt = False,
        extra_files = {},
        extra_links = [],
        extra_mtrees = []):
    """Packages the LLVM multicall binary, its tool links and Clang's builtin headers.

    Args:
        name: Name of the tar target.
        bin_suffix: Executable suffix of the host platform.
        target_compatible_with: Constraints of the tar target.
        prebuilt: Package the published LLVM of this version instead of building Stage 3.
        extra_files: Additional files, keyed by label, with their archive paths.
        extra_links: Additional names in bin/ linking to the multicall binary.
        extra_mtrees: Targets providing mtree fragments, whose runfiles are archived.
    """
    if prebuilt:
        native.alias(
            name = name + "_llvm",
            actual = _prebuilt_select("bin/llvm", exe_suffix = True),
            tags = ["manual"],
        )

        # The binary's own resource directory: headers from source could disagree with it.
        native.alias(
            name = name + "_resource_dir",
            actual = _prebuilt_select("builtin_resource_dir"),
            tags = ["manual"],
        )

        directory_mtree(
            name = name + "_builtin_headers_mtree",
            srcs = [name + "_resource_dir"],
            dest = "lib/clang/" + LLVM_VERSION_MAJOR,
            tags = ["manual"],
        )

        bin_files = {":" + name + "_llvm": "bin/llvm" + bin_suffix}
        resource_srcs = [name + "_builtin_headers_mtree"]
    else:
        mtree_spec(
            name = name + "_builtin_headers_mtree_",
            srcs = [
                "@llvm-project//clang:builtin_headers_files",
            ],
            tags = ["manual"],
        )

        mtree_mutate(
            name = name + "_builtin_headers_mtree",
            mtree = name + "_builtin_headers_mtree_",
            strip_prefix = "clang/lib/Headers",
            package_dir = "lib/clang/{}/include".format(LLVM_VERSION_MAJOR),
            tags = ["manual"],
        )

        bin_files = {
            "//toolchain/bootstrap/stage3:llvm": "bin/llvm" + bin_suffix,
            "@llvm-project//compiler-rt:asan_ignorelist": "lib/clang/{llvm_major}/share/asan_ignorelist.txt",
            "@llvm-project//compiler-rt:msan_ignorelist": "lib/clang/{llvm_major}/share/msan_ignorelist.txt",
        }
        resource_srcs = ["@llvm-project//clang:builtin_headers_files"]

    bin_files = bin_files | extra_files

    mtree(
        name = name + "_bins_mtree",
        files = bin_files,
        symlinks = {
            "bin/" + binary + bin_suffix: "llvm" + bin_suffix
            for binary in ["clang-{llvm_major}"] + TOOLCHAIN_BINARIES + extra_links
        },
        format = {
            "llvm_major": LLVM_VERSION_MAJOR,
        },
        tags = ["manual"],
    )

    native.genrule(
        name = name + "_mtree",
        srcs = [
            name + "_bins_mtree",
            name + "_builtin_headers_mtree",
        ] + extra_mtrees,
        cmd = """\
            cat $(SRCS) > $(@)
        """,
        outs = [
            name + "_mtree_spec.mtree",
        ],
        tags = ["manual"],
    )

    tar(
        name = name,
        srcs = bin_files.keys() + resource_srcs + extra_mtrees,
        args = [
            "--options",
            "zstd:compression-level=22",
        ],
        compress = "zstd",
        mtree = name + "_mtree",
        tags = ["manual"],
        target_compatible_with = target_compatible_with,
    )
