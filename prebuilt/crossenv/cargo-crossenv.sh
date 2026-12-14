#!/bin/sh
# Runs cargo with this toolchain as the C/C++ compiler, archiver and linker of
# every --target, e.g. `cargo crossenv build --target x86_64-unknown-linux-musl`.
# `cargo-crossenv env <triple>...` prints the same settings as shell exports.
set -eu

# Package managers expose tools through symlinks; the sysroots sit next to the real file.
self=$0
while [ -L "$self" ]; do
  link=$(readlink -- "$self")
  case $link in
    /*) self=$link ;;
    *) self=$(dirname -- "$self")/$link ;;
  esac
done
bin=$(cd -- "$(dirname -- "$self")" && pwd -P)

die() {
  echo "cargo-crossenv: $*" >&2
  exit 1
}

# Clang has no spelling for rustc's windows-gnullvm environment.
clang_triple() {
  case $1 in
    *-pc-windows-gnullvm) printf '%s' "${1%%-*}-w64-windows-gnu" ;;
    *) printf '%s' "$1" ;;
  esac
}

require() {
  [ -f "$bin/$(clang_triple "$1").cfg" ] || die "no sysroot for $1 in $(dirname -- "$bin")"
}

quote() {
  printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"
}

exports() {
  lower=$(printf '%s' "$1" | tr '.-' '__')
  upper=$(printf '%s' "$lower" | tr 'a-z' 'A-Z')
  clang=$(clang_triple "$1")
  for setting in \
    "CC_$lower=$bin/$clang-clang" \
    "CXX_$lower=$bin/$clang-clang++" \
    "AR_$lower=$bin/llvm-ar" \
    "RANLIB_$lower=$bin/llvm-ranlib" \
    "CXXSTDLIB_$lower=c++" \
    "CARGO_TARGET_${upper}_LINKER=$bin/$clang-clang"; do
    printf 'export %s=%s\n' "${setting%%=*}" "$(quote "${setting#*=}")"
  done
}

if [ "${1-}" = env ]; then
  shift
  [ $# -gt 0 ] || die "usage: cargo-crossenv env <triple>..."
  for target in "$@"; do require "$target"; done
  for target in "$@"; do exports "$target"; done
  exit 0
fi

# Cargo passes the subcommand name first when run as `cargo crossenv`.
[ "${1-}" = crossenv ] && shift

targets=
expect_target=
for arg in "$@"; do
  if [ -n "$expect_target" ]; then
    targets="$targets $arg"
    expect_target=
    continue
  fi
  case $arg in
    --) break ;;
    --target) expect_target=1 ;;
    --target=*) targets="$targets ${arg#--target=}" ;;
  esac
done
[ -n "$targets" ] || targets=${CARGO_BUILD_TARGET-}
[ -n "$targets" ] || die "pass --target <triple> (or set CARGO_BUILD_TARGET)"

for target in $targets; do
  require "$target"
  eval "$(exports "$target")"
done

exec "${CARGO:-cargo}" "$@"
