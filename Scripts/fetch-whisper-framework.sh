#!/usr/bin/env bash
# Fetch the whisper.cpp prebuilt xcframework and place it at Frameworks/whisper.xcframework.
# The zip nests the framework under build-apple/, which SwiftPM cannot consume as a remote
# binary target, so we download, unpack, and move it into place as a local binary target.
set -euo pipefail

VERSION="${1:-v1.9.2}"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
URL="https://github.com/ggml-org/whisper.cpp/releases/download/${VERSION}/whisper-${VERSION}-xcframework.zip"
DEST="${REPO_ROOT}/Frameworks/whisper.xcframework"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

echo "Downloading ${URL}"
curl -fSL -o "${tmp}/whisper.zip" "${URL}"
unzip -q "${tmp}/whisper.zip" -d "${tmp}/unzipped"

src="$(find "${tmp}/unzipped" -maxdepth 3 -name 'whisper.xcframework' -type d | head -1)"
if [ -z "${src}" ]; then
  echo "error: whisper.xcframework not found in archive" >&2
  exit 1
fi

mkdir -p "${REPO_ROOT}/Frameworks"
rm -rf "${DEST}"
cp -R "${src}" "${DEST}"
echo "Placed ${DEST}"
