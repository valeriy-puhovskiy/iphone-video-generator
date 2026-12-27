#!/usr/bin/env bash
# Fetch the pinned Mirage engine into Packages/Mirage (not committed:
# it contains a ~50 MB XCFramework and vendored C++ submodules).
#
# Pinned: haplollc/Mirage @ f7cb1175929afce13bedd19e02a6660bc9d4535e
# Native XCFramework release sdcpp-0.4.3 (digest-checked by Mirage's own
# fetch script; falls back to building pinned sources with Xcode/CMake).
set -euo pipefail
cd "$(dirname "$0")/.."

MIRAGE_COMMIT="f7cb1175929afce13bedd19e02a6660bc9d4535e"
DEST="Packages/Mirage"

if [ -d "$DEST/.git" ]; then
  current="$(git -C "$DEST" rev-parse HEAD)"
  if [ "$current" != "$MIRAGE_COMMIT" ]; then
    echo "Mirage at $current, expected $MIRAGE_COMMIT — re-cloning"
    rm -rf "$DEST"
  fi
fi

if [ ! -d "$DEST/.git" ]; then
  mkdir -p Packages
  git clone https://github.com/haplollc/Mirage "$DEST"
  git -C "$DEST" checkout --detach "$MIRAGE_COMMIT"
  git -C "$DEST" submodule update --init --recursive
fi

# Downloads the matching prebuilt XCFramework (digest-verified) or builds
# it from the pinned sources. Requires macOS + Xcode; on GitHub Actions
# the runner provides both, plus `gh` for the release download.
(cd "$DEST" && ./Scripts/fetch-xcframework.sh)

test -d "$DEST/Frameworks/sdcpp.xcframework"
echo "Mirage ready at $MIRAGE_COMMIT"
