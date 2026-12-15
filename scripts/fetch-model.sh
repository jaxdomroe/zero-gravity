#!/bin/bash
# Downloads the speech recognition model (about 600 MB) and checks every file. Continues where it left off.
set -euo pipefail
source "$(dirname "$0")/common.sh"

SOURCE="https://huggingface.co/FluidInference/parakeet-unified-en-0.6b-coreml/resolve/d32e972dd4315f1dc3f6be28fb2aab0ab3e80358"
CHECKSUMS="$ROOT/scripts/speech-model.sha256"

mkdir -p "$MODEL"
cd "$MODEL"
while read -r sum file; do
  if [ -f "$file" ] && echo "$sum  $file" | shasum -a 256 --check --status; then continue; fi
  mkdir -p "$(dirname "$file")"
  progress=(--silent --show-error)
  if [ -t 1 ] && [[ "$file" == *encoder*weight.bin ]]; then progress=(--progress-bar); fi
  curl --fail --location --retry 4 --continue-at - "${progress[@]}" --output "$file.part" "$SOURCE/$file" ||
    fail "The speech model could not be downloaded." "Check your internet connection and run setup again. It continues where it stopped."
  if ! echo "$sum  $file.part" | shasum -a 256 --check --status; then
    rm -f "$file.part"
    fail "The download of $file was damaged." "Run setup again to repeat it."
  fi
  mv "$file.part" "$file"
done <"$CHECKSUMS"
