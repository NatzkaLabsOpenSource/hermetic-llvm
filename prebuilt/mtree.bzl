load("@bazel_skylib//rules/directory:providers.bzl", "DirectoryInfo")

def _mtree_impl(ctx):
    lines = []

    for tgt, dst in ctx.attr.files.items():
        files = tgt.files.to_list()
        if len(files) != 1:
            fail("{} must provide exactly one file".format(tgt.label))
        lines.append(
            "%s uid=0 gid=0 time=1672560000 mode=0755 type=file nlink=1 content=%s" %
            (dst, files[0].path),
        )

    for link_path, target in ctx.attr.symlinks.items():
        lines.append(
            "%s uid=0 gid=0 time=1672560000 mode=0755 type=link link=%s" %
            (link_path, target),
        )

    content = "\n".join(lines)

    if ctx.attr.format:
        content = content.format(**ctx.attr.format)

    out = ctx.actions.declare_file(ctx.attr.name)

    ctx.actions.write(
        output = out,
        content = content + "\n",
    )

    return [
        DefaultInfo(files = depset([out])),
    ]

mtree = rule(
    implementation = _mtree_impl,
    attrs = {
        "files": attr.label_keyed_string_dict(allow_files = True),
        "format": attr.string_dict(),
        "symlinks": attr.string_dict(),
    },
)

def mtree_file_line(path, content):
    """Returns the mtree entry of a data file.

    Args:
        path: Path of the file in the archive.
        content: Path of the file to archive, relative to the execution root.

    Returns:
        The mtree line.
    """

    # nlink=1: outputs Bazel stores as one inode must not become hard links, which proto cannot unpack.
    return "{} uid=0 gid=0 time=1672560000 mode=0644 type=file nlink=1 content={}".format(
        path.replace(" ", "\\040"),
        content.replace(" ", "\\040"),
    )

def _entry(dest, prefix_len, rename, f):
    # Some kernel header archives were packed on macOS and carry AppleDouble files.
    if f.basename.startswith("._"):
        return None
    path = f.path[prefix_len:]
    if rename:
        old, new = rename
        if not path.startswith(old):
            return None
        path = new + path[len(old):]
    return mtree_file_line(dest + "/" + path, f.path)

def _mapper(dest, root, rename):
    # A factory: map_each runs after analysis, when a loop variable would be stale.
    prefix_len = len(root) + 1
    return lambda f: _entry(dest, prefix_len, rename, f)

def _roots(target):
    """Returns (root path, files) pairs, files being placed relative to their root."""
    if DirectoryInfo in target:
        # Source directories cannot be expanded; headers_directory enumerates them.
        info = target[DirectoryInfo]
        return [(info.path, info.transitive_files)]
    return [
        (f.path if f.is_directory else f.dirname, depset([f]))
        for f in target[DefaultInfo].files.to_list()
    ]

def add_directory_entries(args, target, dest, rename = None):
    """Adds mtree entries placing a target's files under dest.

    Directories keep their layout; plain files land directly in dest.

    Args:
        args: The Args to add the entries to.
        target: A target providing files, directories or a DirectoryInfo.
        dest: Archive directory to place the files in.
        rename: Optional (old, new) path prefixes; only files under old are added, under new.

    Returns:
        A depset of the files the entries archive.
    """
    inputs = []
    for root, files in _roots(target):
        args.add_all(
            files,
            map_each = _mapper(dest, root, rename),
            expand_directories = True,
            allow_closure = True,
        )
        inputs.append(files)
    return depset(transitive = inputs)

def _directory_mtree_impl(ctx):
    content = ctx.actions.args()
    content.set_param_file_format("multiline")
    inputs = [add_directory_entries(content, src, ctx.attr.dest) for src in ctx.attr.srcs]

    out = ctx.actions.declare_file(ctx.label.name + ".mtree")
    ctx.actions.write(out, content)

    return DefaultInfo(
        files = depset([out]),
        # tar takes its srcs' runfiles as inputs, which keeps them through transitions.
        runfiles = ctx.runfiles(transitive_files = depset(transitive = inputs)),
    )

directory_mtree = rule(
    implementation = _directory_mtree_impl,
    doc = "Writes mtree entries placing the srcs' files under dest, keeping directory layouts.",
    attrs = {
        "dest": attr.string(
            doc = "Archive directory to place the files in.",
            mandatory = True,
        ),
        "srcs": attr.label_list(
            doc = "Files, directories or DirectoryInfo providers to archive.",
            allow_files = True,
        ),
    },
)
