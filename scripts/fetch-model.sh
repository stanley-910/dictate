#!/bin/sh
# Download a model from the catalog in scripts/models.sh into the models dir
# (DICTATE_MODEL_DIR, default ~/.local/share/dictate/models), checksum checked.
# Usage: fetch-model.sh [cohere-q8|cohere-q4|parakeet-v3|whisper-turbo]
#        (q8 and q4 still mean the Cohere ones)
# This only downloads; `dictate config set model PATH` points dictate at it,
# and `dictate setup` does both.
set -eu
. "$(cd "$(dirname "$0")" && pwd)/models.sh"
case "${1:-cohere-q8}" in
  q8) id=cohere-q8 ;;
  q4) id=cohere-q4 ;;
  *) id="${1:-cohere-q8}" ;;
esac
fetch_model "$id"
