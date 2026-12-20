#!/usr/bin/env bash
# Download a whisper ggml model into the app's models directory.
# Usage: fetch-whisper-model.sh [model-short-name]   (default: large-v3-turbo)
# Examples: large-v3-turbo, base.en, small.en, medium.en
set -euo pipefail

NAME="${1:-large-v3-turbo}"
FILE="ggml-${NAME}.bin"
DIR="${HOME}/Library/Application Support/MeetingScribe/models"
URL="https://huggingface.co/ggerganov/whisper.cpp/resolve/main/${FILE}"

mkdir -p "${DIR}"
if [ -f "${DIR}/${FILE}" ]; then
  echo "Already present: ${DIR}/${FILE}"
  exit 0
fi
echo "Downloading ${FILE}"
curl -fSL -o "${DIR}/${FILE}" "${URL}"
echo "Saved ${DIR}/${FILE}"
