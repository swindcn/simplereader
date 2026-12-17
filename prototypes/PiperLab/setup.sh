#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p Resources/Voice
temporary="$(mktemp -d)"
trap 'rm -rf "$temporary"' EXIT
if [ ! -f Resources/Voice/en_US-kristin-medium.onnx ]; then
    curl -fL --retry 2 https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/vits-piper-en_US-kristin-medium.tar.bz2 -o "$temporary/voice.tar.bz2"
    tar -xjf "$temporary/voice.tar.bz2" -C Resources/Voice --strip-components 1 \
        vits-piper-en_US-kristin-medium/en_US-kristin-medium.onnx \
        vits-piper-en_US-kristin-medium/en_US-kristin-medium.onnx.json \
        vits-piper-en_US-kristin-medium/tokens.txt \
        vits-piper-en_US-kristin-medium/MODEL_CARD
fi
for voice in en_US-john-medium en_US-ljspeech-high; do
    if [ ! -f "Resources/Voice/$voice.onnx" ]; then
        mkdir -p "$temporary/$voice"
        curl -fL --retry 2 "https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/vits-piper-$voice.tar.bz2" -o "$temporary/$voice.tar.bz2"
        tar -xjf "$temporary/$voice.tar.bz2" -C "$temporary/$voice" --strip-components 1 \
            "vits-piper-$voice/$voice.onnx" "vits-piper-$voice/tokens.txt" "vits-piper-$voice/MODEL_CARD"
        cp "$temporary/$voice/$voice.onnx" "Resources/Voice/$voice.onnx"
        cp "$temporary/$voice/tokens.txt" "Resources/Voice/$voice-tokens.txt"
        cp "$temporary/$voice/MODEL_CARD" "Resources/Voice/$voice-MODEL_CARD"
    fi
done
if [ ! -f Resources/Voice/lexicon-en-us.txt ]; then
    curl -fL --retry 2 https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/lexicon-en-us.txt -o Resources/Voice/lexicon-en-us.txt
fi
node -e '
const fs = require("fs"), crypto = require("crypto");
const manifest = JSON.parse(fs.readFileSync("Resources/voice-manifest.json"));
for (const [file, key] of [["en_US-kristin-medium.onnx", "modelSHA256"], ["tokens.txt", "tokensSHA256"], ["lexicon-en-us.txt", "lexiconSHA256"]]) {
  const digest = crypto.createHash("sha256").update(fs.readFileSync("Resources/Voice/" + file)).digest("hex");
  if (digest !== manifest[key]) throw Error("SHA-256 mismatch: " + file);
  console.log(file + ": verified");
}'
node -e '
const fs = require("fs"), crypto = require("crypto");
const manifest = JSON.parse(fs.readFileSync("Resources/voice-manifest.json"));
for (const voice of manifest.additionalVoices) {
  for (const [file, key] of [[voice.voice + ".onnx", "modelSHA256"], [voice.voice + "-tokens.txt", "tokensSHA256"]]) {
    const digest = crypto.createHash("sha256").update(fs.readFileSync("Resources/Voice/" + file)).digest("hex");
    if (digest !== voice[key]) throw Error("SHA-256 mismatch: " + file);
    console.log(file + ": verified");
  }
}'
cp Resources/voice-manifest.json Resources/Voice/assets.json
xcodegen generate
