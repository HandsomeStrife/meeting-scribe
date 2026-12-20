#!/usr/bin/env bash
# Download the sherpa-onnx speaker-diarisation models into the app support dir
# and rename them to the two names ScribeDiarize expects.
set -euo pipefail

MODELS_DIR="${HOME}/Library/Application Support/MeetingScribe/models"
mkdir -p "${MODELS_DIR}"

SEG_DEST="${MODELS_DIR}/sherpa-segmentation.onnx"
EMB_DEST="${MODELS_DIR}/sherpa-embedding.onnx"

SEG_URL="https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-segmentation-models/sherpa-onnx-pyannote-segmentation-3-0.tar.bz2"
EMB_URL="https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-recongition-models/3dspeaker_speech_eres2net_base_sv_zh-cn_3dspeaker_16k.onnx"

tmp="$(mktemp -d)"
trap 'rm -rf "${tmp}"' EXIT

if [ ! -f "${SEG_DEST}" ]; then
  echo "Downloading segmentation model..."
  curl -fsSL "${SEG_URL}" -o "${tmp}/seg.tar.bz2"
  tar -xjf "${tmp}/seg.tar.bz2" -C "${tmp}"
  cp "${tmp}/sherpa-onnx-pyannote-segmentation-3-0/model.onnx" "${SEG_DEST}"
  echo "  -> ${SEG_DEST}"
else
  echo "Segmentation model already present."
fi

if [ ! -f "${EMB_DEST}" ]; then
  echo "Downloading speaker-embedding model..."
  curl -fsSL "${EMB_URL}" -o "${EMB_DEST}"
  echo "  -> ${EMB_DEST}"
else
  echo "Embedding model already present."
fi

echo "Done."
