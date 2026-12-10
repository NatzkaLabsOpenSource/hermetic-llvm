#!/usr/bin/env bash

# Builds the crossenv archives for a crossenv-<LLVM version>-<build> tag on top of
# the published LLVM prebuilts, so no remote execution is needed.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
cd "${REPO_ROOT}"

LLVM_VERSION=$(sed -nE 's/^LLVM_VERSION = "([^"]+)"$/\1/p' MODULE.bazel)
TAG="${GITHUB_REF_NAME:-$(git describe --tags --exact-match)}"
VERSION="${TAG#crossenv-}"

if [[ ! "${TAG}" =~ ^crossenv-${LLVM_VERSION//./\\.}-[0-9]+$ ]]; then
  echo "Tag must be crossenv-${LLVM_VERSION}-<build> (got ${TAG})" >&2
  exit 1
fi

HOSTS=(
  linux_amd64_musl linux-amd64  prebuilt_crossenv_release
  linux_arm64_musl linux-arm64  prebuilt_crossenv_release
  macos_arm64      darwin-arm64 prebuilt_crossenv_release
  windows_amd64    windows-amd64 prebuilt_windows_crossenv_release
  windows_arm64    windows-arm64 prebuilt_windows_crossenv_release
)

targets=()
for ((i=0; i<${#HOSTS[@]}; i+=3)); do
  targets+=("//prebuilt/crossenv:prebuilt_for_${HOSTS[i]}")
done

# The repository's .bazelrc points at the upstream project's BuildBuddy; build without it.
bazel build \
  --config=release \
  --repository_cache="${HOME}/.cache/bazel-repo" \
  --bes_backend= \
  --remote_cache= \
  --experimental_remote_downloader= \
  "${targets[@]}"

rm -rf release
mkdir -p release

for ((i=0; i<${#HOSTS[@]}; i+=3)); do
  src="bazel-out/${HOSTS[i]}-opt/bin/prebuilt/crossenv/${HOSTS[i+2]}.tar.zst"
  dest="release/llvm-crossenv-${VERSION}-${HOSTS[i+1]}.tar.zst"

  if [[ ! -f "${src}" ]]; then
    echo "Expected archive not found at ${src}" >&2
    exit 1
  fi

  cp "${src}" "${dest}"
done

(cd release && shasum -a 256 *.tar.zst > SHA256.txt)

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  echo "version=${VERSION}" >> "${GITHUB_OUTPUT}"
fi
