# Models the installer offers, each pinned to a revision and checksum.
# Sourced by setup.sh and fetch-model.sh; not run on its own.
#
# Cohere Transcribe is the model hum is built and tuned for: the text
# rules, chunking and seam checks were all tuned on its output. Version 2
# (cohere2-*) is the default; the first version (cohere-*) is still offered.
# The others load and run through the same transcribe.cpp, as an option,
# but get less testing.
#
# id|file|repo|revision|sha256|bytes|name|summary
MODELS='cohere2-q8|cohere-transcribe-2.0-Q8_0.gguf|handy-computer/cohere-transcribe-2.0-gguf|c5ee570b152bafdede71a08da15a10526d889209|5541edf296d1c2eac72aa299d653ad750dc1161c8986e1a3df560c3f1507d9ca|2352361856|Cohere Transcribe 2 Q8|best accuracy; 14 languages
cohere2-q4|cohere-transcribe-2.0-Q4_K_M.gguf|handy-computer/cohere-transcribe-2.0-gguf|c5ee570b152bafdede71a08da15a10526d889209|27ce7f9d9a69bf00353e8d69a17a4a79f070fad993a3e836ab76514589da8890|1404711296|Cohere Transcribe 2 Q4|close to Q8 with less memory; 14 languages
cohere-q8|cohere-transcribe-03-2026-Q8_0.gguf|handy-computer/cohere-transcribe-03-2026-gguf|7353b6040bdc1be9e5a3823d99d5fe12afe88264|931916663432fd895423a4291a8400221802b288967ca2d435fc5e3141c9e71e|2410655232|Cohere Transcribe 1 Q8|the previous version; 14 languages
cohere-q4|cohere-transcribe-03-2026-Q4_K_M.gguf|handy-computer/cohere-transcribe-03-2026-gguf|7353b6040bdc1be9e5a3823d99d5fe12afe88264|0ea56826d8bd5d74b7143a4a04e022dc1bb75452cfae49d98b6acb0c1d16a1fb|1558162944|Cohere Transcribe 1 Q4|the previous version, smaller; 14 languages
parakeet-v3|parakeet-tdt-0.6b-v3-Q8_0.gguf|handy-computer/parakeet-tdt-0.6b-v3-gguf|d8d8c32cb2017c57e5307767343e97870f8a7f53|5859f77944efcd8eafa23a6350731960b2b55b2203df51f319665c807d802cc7|739508576|Parakeet TDT 0.6B v3|fastest and smallest; 25 European languages, detected automatically
whisper-turbo|whisper-large-v3-turbo-Q8_0.gguf|handy-computer/whisper-large-v3-turbo-gguf|18ada752005f5fddef499256f9a458d0b37a203a|257aa7ec9121c22c167d5e2c49e3e76b4ba0e6e27ebc13074eba0a80f8190220|886381728|Whisper large-v3-turbo|99 languages'

# Languages Cohere Transcribe was trained on (BCP-47 codes for `language`).
COHERE_LANGUAGES='en English
fr French
de German
es Spanish
it Italian
pt Portuguese
nl Dutch
pl Polish
el Greek
ar Arabic
ja Japanese
zh Chinese
vi Vietnamese
ko Korean'

MODEL_DIR="${HUM_MODEL_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/hum/models}"

# model_field ID N: field N (1-based) of the catalog line for ID.
model_field() {
  printf '%s\n' "$MODELS" | awk -F'|' -v id="$1" -v n="$2" '$1 == id { print $n }'
}

model_ids() { printf '%s\n' "$MODELS" | cut -d'|' -f1; }

# model_size ID: "2.4 GB".
model_size() {
  model_field "$1" 6 | awk '{ if ($1 >= 1e9) printf "%.1f GB", $1 / 1e9; else printf "%d MB", $1 / 1e6 }'
}

model_path() { printf '%s/%s\n' "$MODEL_DIR" "$(model_field "$1" 2)"; }

# model_id_for_path PATH: the catalog id of a downloaded file, if any.
model_id_for_path() {
  base="$(basename "$1")"
  printf '%s\n' "$MODELS" | awk -F'|' -v f="$base" '$2 == f { print $1 }'
}

# fetch_model ID: download into MODEL_DIR (resuming a partial download) and
# check the SHA-256. A file already there is checked, not fetched again.
fetch_model() {
  id="$1"
  file="$(model_field "$id" 2)"
  [ -n "$file" ] || { echo "unknown model: $id (one of: $(model_ids | tr '\n' ' '))" >&2; return 2; }
  repo="$(model_field "$id" 3)"
  rev="$(model_field "$id" 4)"
  sha="$(model_field "$id" 5)"
  dest="$MODEL_DIR/$file"
  mkdir -p "$MODEL_DIR"
  if [ -f "$dest" ]; then
    if [ "$(shasum -a 256 "$dest" | cut -d' ' -f1)" = "$sha" ]; then
      echo "already downloaded: $dest"
      return 0
    fi
    echo "$dest does not match its checksum; downloading it again"
    mv "$dest" "$dest.part"
  fi
  url="https://huggingface.co/$repo/resolve/$rev/$file"
  echo "downloading $(model_field "$id" 7) ($(model_size "$id")) from huggingface.co"
  # -C - resumes a .part left by an interrupted run. A connection that stalls
  # (under 1 KB/s for a minute) gives up rather than hang; running it again resumes.
  curl -fL -C - --retry 3 --connect-timeout 20 --speed-limit 1024 --speed-time 60 \
    --progress-bar -o "$dest.part" "$url" || return 1
  actual="$(shasum -a 256 "$dest.part" | cut -d' ' -f1)"
  if [ "$actual" != "$sha" ]; then
    rm -f "$dest.part"
    echo "checksum mismatch for $file (got $actual); deleted the download, try again" >&2
    return 1
  fi
  mv "$dest.part" "$dest"
  echo "saved $dest"
}
