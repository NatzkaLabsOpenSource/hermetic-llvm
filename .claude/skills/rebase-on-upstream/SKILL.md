---
name: rebase-on-upstream
description: Rebase this fork's main (NatzkaLabsOpenSource/hermetic-llvm) onto upstream hermeticbuild/hermetic-llvm main, verify the crossenv packaging, push, and cut a crossenv release when the archives changed. Use when asked to sync, update or rebase the fork with upstream, or to release a new crossenv.
---

# Rebase the fork on upstream

The fork's `main` is upstream `main` plus a short stack of fork-only commits: the
crossenv packaging (`prebuilt/crossenv/`, the `prebuilt` option of
`prebuilt/llvm/llvm_release.bzl`, `prebuilt/mtree.bzl`), the release workflow
(`.github/workflows/crossenv-release.{yml,sh}`), README notes and this skill. Keep it
that way: rebase, never merge upstream into `main`. Work on `main` itself, because tag
workflows run from it.

Run the shell snippets with bash; several rely on bash word splitting.

## 1. Prepare

1. Require a clean tree on `main`: `git status --porcelain` must be empty and
   `git branch --show-current` must print `main`. Otherwise stop and ask.
2. Find the remotes by URL, not by name: the upstream remote points at
   `github.com/hermeticbuild/hermetic-llvm` and the fork remote at
   `github.com/NatzkaLabsOpenSource/hermetic-llvm`. Add a missing one as `upstream`
   or `origin` respectively. The commands below say `upstream` and `origin`.
3. `git fetch upstream && git fetch origin`. If local `main` differs from
   `origin/main`, stop and ask which one is right.
4. Record the starting point and keep a backup:
   `old=$(git rev-parse main); git branch -f backup/main-$(date +%Y%m%d) main`.
5. Show the fork stack, `git log --oneline upstream/main..main`, and what upstream
   added, `git log --oneline main..upstream/main`. If there is nothing new upstream,
   say so and stop.

## 2. Review upstream changes that matter here

Look at what upstream changed in these paths (`git diff --stat $(git merge-base main upstream/main) upstream/main -- <path>`),
because the crossenv depends on their names and layout:

- `MODULE.bazel` (`LLVM_VERSION`) and `extensions/llvm_toolchain_minimal_index.json`:
  `prebuilt_for_*` packages the published LLVM of `LLVM_VERSION`. If
  `latest_by_llvm_version` has no entry for the new version, upstream has not published
  its prebuilts yet; the release cannot be built until it has, so stop and report.
- `toolchain/selects.bzl`, `toolchain/llvm/llvm.bzl`: the `@llvm-toolchain-minimal-<os>-<arch>`
  repositories, their `bin/llvm` and `builtin_resource_dir` targets.
- `platforms/`, `constraints/libc/`: `//platforms:linux_<cpu>_gnu.<version>`,
  `//platforms:linux_<cpu>_musl`, `//platforms/config:<os>_<cpu>`, `//platforms/config:gnu`
  and `:musl`.
- `runtimes/` (glibc, musl, libcxx, libunwind, `crt_objects_directory`,
  `resource_directory_default`), `kernel/`, `directory.bzl` (`headers_directory`).
- `prebuilt/` and `tools/defs.bzl` (`TOOLCHAIN_BINARIES`).
- `.github/workflows/`: note any new workflow with `push`, `tag` or `schedule`
  triggers. The fork keeps upstream's own workflows disabled in its Actions settings
  (they expect upstream's BuildBuddy secrets), so tell the user to disable new ones.

## 3. Rebase

`git rebase upstream/main`. Commits upstream already contains become empty and are
dropped; mention them. When resolving conflicts, keep upstream's change and re-apply the
fork's on top:

- `prebuilt/llvm/llvm_release.bzl`: upstream's packaging, plus the fork's `prebuilt`,
  `extra_files`, `extra_links` and `extra_mtrees` parameters and the `_prebuilt_select`
  helper.
- `prebuilt/mtree.bzl`: the `mtree` rule writes `content=<file path>` rather than
  `$(location ...)` (aliases break `$(location)`), plus the shared directory helpers
  and `directory_mtree`.
- `.github/workflows/llvm-prebuilt.sh`: upstream's script, plus the `CROSSENV_PLATFORMS`
  block and the `//prebuilt/crossenv:all` build target.
- `README.md`: both texts.

If a conflict needs a judgement call beyond that, stop and ask.

## 4. Verify

Stop at the first failure and report it with the output. Step 3 (and the comparison in
step 6) runs Linux binaries, so it needs a Linux machine or VM, x86_64 or aarch64; on
macOS, ask the user to run it there.

1. Lint: `bazel run //gazelle:gazelle -- -mode=diff` prints no diff, and
   `bazel run //internal_tools:buildifier.check` passes.
2. Analysis of every crossenv host:

   ```bash
   hosts="linux_amd64_musl linux_arm64_musl macos_arm64 windows_amd64 windows_arm64"
   bazel build --config=release --nobuild $(for h in $hosts; do
     echo //prebuilt/crossenv:for_$h //prebuilt/crossenv:prebuilt_for_$h; done)
   ```

3. Build the archive for this machine and smoke-test all five targets:

   ```bash
   case $(uname -m) in x86_64) h=linux_amd64_musl; host=x86_64 ;; aarch64) h=linux_arm64_musl; host=aarch64 ;; esac
   bazel build --config=release //prebuilt/crossenv:prebuilt_for_$h
   archive=bazel-out/$h-opt/bin/prebuilt/crossenv/prebuilt_crossenv_release.tar.zst
   t=$(mktemp -d); tar --zstd -xf "$archive" -C "$t"
   printf '#include <stdio.h>\nint main(void){puts("c ok");return 0;}\n' > "$t/h.c"
   printf '#include <stdexcept>\n#include <cstdio>\nint main(){try{throw std::runtime_error("x");}catch(const std::exception&){std::puts("c++ ok");}}\n' > "$t/h.cc"
   for triple in x86_64-unknown-linux-gnu aarch64-unknown-linux-gnu x86_64-unknown-linux-musl aarch64-unknown-linux-musl x86_64-w64-windows-gnu; do
     "$t/bin/clang" --target=$triple -Wall -Werror "$t/h.c" -o "$t/c_$triple"
     "$t/bin/$triple-clang++" "$t/h.cc" -o "$t/cc_$triple"
   done
   "$t/bin/clang" --target=x86_64-pc-windows-gnu "$t/h.c" -o "$t/c_x86_64-pc-windows-gnu"
   "$t/cc_$host-unknown-linux-gnu" && "$t/cc_$host-unknown-linux-musl"
   "$t/bin/llvm-objdump" -T "$t/cc_x86_64-unknown-linux-gnu" | grep -o 'GLIBC_[0-9.]*' | sort -uV | tail -1
   file "$t"/cc_*-musl
   "$t/bin/llvm-readobj" --coff-imports "$t/cc_x86_64-w64-windows-gnu.exe" | grep Name: | sort -u
   ```

   Expect `c++ ok` twice, a glibc version no newer than the floor set in `TARGETS` of
   `prebuilt/crossenv/BUILD.bazel` (2.35), `statically linked` for both musl
   binaries, and only `KERNEL32.dll` and `api-ms-win-crt-*` DLLs imported by the
   Windows binary, which can't run here. `x86_64-pc-windows-gnu` is the triple cc-rs
   passes for Rust's `x86_64-pc-windows-gnullvm`. Delete `$t` afterwards.
4. Optionally, when the release workflow or scripts changed, run the release script the
   way CI does and delete its output:
   `GITHUB_REF_NAME=crossenv-<LLVM_VERSION>-999 bash .github/workflows/crossenv-release.sh && rm -rf release`.

## 5. Push

Ask the user before pushing; this rewrites the fork's `main`. Then
`git push --force-with-lease=main:$old origin main`. If the lease is rejected, someone
pushed meanwhile: fetch, show the new commits and ask.

## 6. Release, if the archives changed

The archives are reproducible, so compare instead of guessing:

1. Find the latest release tag: `git ls-remote --tags origin 'crossenv-*'`.
2. Fetch its checksums,
   `https://github.com/NatzkaLabsOpenSource/hermetic-llvm/releases/download/<tag>/SHA256.txt`,
   and compare the `linux-amd64` or `linux-arm64` line (this machine's archive, from step
   4.3) with `sha256sum "$archive"`. Equal means nothing to release.
3. Otherwise propose the tag `crossenv-<LLVM_VERSION>-<n>`: `n` restarts at 1 for a new
   LLVM version and otherwise increments the latest tag's number. Never reuse a tag, and
   skip `crossenv-23.1.6-1`, which an earlier test build already used. After the user
   agrees: `git tag <tag> main && git push origin <tag>`.
4. The "Crossenv Release" workflow publishes the archives. Point the user at the
   Actions run, and remind them that consumers (natzka's proto plugin) pin the version
   and need a bump.
