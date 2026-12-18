# shellcheck shell=bash
# Pin one DFlash2 revision and verify its weight file before installing it.

QWEN4_DRAFT_REPO="incoai/Qwen4-35B-A3B-DFlash2"
QWEN4_DRAFT_COMMIT="c5a9152602aa9af9165e518f1df3aa09688217fe"
QWEN4_DRAFT_WEIGHTS="model.safetensors"
QWEN4_DRAFT_WEIGHTS_SIZE="790326328"
QWEN4_DRAFT_RADIXARK_WEIGHTS_SIZE="790326352"
QWEN4_DRAFT_WEIGHTS_SHA256="9b707b7f542bedc150929ccaa303f1d9a86214d9ea8dabdb24f09189373881a1"
QWEN4_DRAFT_CONFIG_SHA256="62812584d0cb5a1824a8141d7996cd546a97df952fe785a8e6e0c07e96a0801f"

# Check installed weights by size. Downloaded weights are also verified by SHA-256.
qwen4_draft_ok() {
  local dir="${1:-$QWEN4_DRAFT_DIR}"
  [ -n "$dir" ] && [ -f "$dir/config.json" ] && [ -f "$dir/$QWEN4_DRAFT_WEIGHTS" ] || return 1
  local size; size="$(stat -f %z "$dir/$QWEN4_DRAFT_WEIGHTS" 2>/dev/null)"
  [ "$size" = "$QWEN4_DRAFT_WEIGHTS_SIZE" ] || [ "$size" = "$QWEN4_DRAFT_RADIXARK_WEIGHTS_SIZE" ]
}

# Publish only the two verified files. Never move a user's model or overwrite a conflict.
qwen4_copy_legacy_draft() (
  local source="$1" dest="$2" stage
  [ ! -e "$dest" ] && [ ! -L "$dest" ] || return 1
  [ "$(stat -f %z "$source/$QWEN4_DRAFT_WEIGHTS")" = "$QWEN4_DRAFT_WEIGHTS_SIZE" ] || return 1
  mkdir -p "${dest%/*}" && stage="$(mktemp -d "${dest%/*}/.locopus-draft.XXXXXX")" || return 1
  trap 'rm -f "$stage/config.json" "$stage/$QWEN4_DRAFT_WEIGHTS"; rmdir "$stage" 2>/dev/null || :' EXIT
  cp "$source/config.json" "$source/$QWEN4_DRAFT_WEIGHTS" "$stage/" || return 1
  (cd "$stage" && printf '%s  %s\n' "$QWEN4_DRAFT_CONFIG_SHA256" config.json \
      "$QWEN4_DRAFT_WEIGHTS_SHA256" "$QWEN4_DRAFT_WEIGHTS" | /usr/bin/shasum -a 256 -c - >/dev/null) || return 1
  qwen4_rename "$stage" "$dest" || return 1
  trap - EXIT
)

# Only setup and model selection may migrate files. Status probes stay read-only.
qwen4_prepare_draft() {
  local shared source record
  shared="$(qwen4_default_draft_dir)"
  source="$QWEN4_DRAFT_DIR"
  if qwen4_draft_ok "$source"; then
    # Preserve explicit custom paths. Only the old automatic directory needs migration.
    case "$source" in */Qwen4-35B-A3B-DFlash2) ;; *) return 0 ;; esac
  else
    source="$(qwen4_store_dir)/Qwen4-35B-A3B-DFlash2"
  fi
  if ! qwen4_draft_ok "$shared" && qwen4_draft_ok "$source"; then
    if qwen4_copy_legacy_draft "$source" "$shared"; then
      record="$(stat -f %z "$shared/config.json"):$QWEN4_DRAFT_CONFIG_SHA256"
      record="$record,$QWEN4_DRAFT_WEIGHTS_SIZE:$QWEN4_DRAFT_WEIGHTS_SHA256"
      qwen4_add_file_record "$shared" "$record" || return 1
    else
      # A full disk, conflict or alternate draft must not break an existing setup.
      qwen4_log "draft: could not migrate $source to $shared; keeping the original"
      shared="$source"
    fi
  fi
  QWEN4_DRAFT_DIR="$shared"
}

qwen4_draft_download() {
  local dir="$1" base part sum
  base="https://huggingface.co/$QWEN4_DRAFT_REPO/resolve/$QWEN4_DRAFT_COMMIT"
  mkdir -p "$dir" || return 1
  qwen4_log "$(printf 'draft: downloading %s@%s to %s' "$QWEN4_DRAFT_REPO" "$QWEN4_DRAFT_COMMIT" "$dir")"

  curl -fsSL --retry 3 --max-time 60 -o "$dir/config.json.part" "$base/config.json" || {
    qwen4_warn "$(locopus_text 'Could not download the draft model. Check your connection and retry setup.')"
    return 1
  }
  if [ "$(shasum -a 256 "$dir/config.json.part" | awk '{print $1}')" != "$QWEN4_DRAFT_CONFIG_SHA256" ]; then
    rm -f "$dir/config.json.part"
    qwen4_warn "$(locopus_text 'The draft model config.json checksum did not match. Retry setup.')"
    return 1
  fi
  mv "$dir/config.json.part" "$dir/config.json"

  part="$dir/$QWEN4_DRAFT_WEIGHTS.part"
  if ! curl -fL --retry 5 --retry-delay 3 -C - --progress-bar -o "$part" "$base/$QWEN4_DRAFT_WEIGHTS"; then
    qwen4_warn "$(locopus_text 'The draft model download was interrupted. Retry setup.')"
    return 1
  fi
  locopus_printf 'Checking the checksum…\n'
  sum="$(shasum -a 256 "$part" | awk '{print $1}')"
  if [ "$sum" != "$QWEN4_DRAFT_WEIGHTS_SHA256" ]; then
    rm -f "$part"
    qwen4_warn "$(locopus_text 'The draft model checksum did not match. Retry setup.')"
    return 1
  fi
  mv "$part" "$dir/$QWEN4_DRAFT_WEIGHTS"
  qwen4_log 'draft: SHA-256 verified'
  return 0
}

# Splash 1.8.2 resolves the stock Qwen4 tiktoken vocabulary from this exact
# release in its offline Hub cache. Never write to the user's MLX directory.
QWEN4_TOKENIZER_REV=c93e56b88723044caa5fb44d752795e41f7a0cc8
qwen4_tokenizer_dir() {
  printf '%s/hf/hub/models--Qwen--Qwen4-35B-A3B/snapshots/%s/tokenizer-compat' "$QWEN4_HOME" "$QWEN4_TOKENIZER_REV"
}

qwen4_needs_tokenizer() {
  local model="$QWEN4_MODEL_PATH"
  [ -d "$model" ] && [ -f "$model/tiktoken.model" ] &&
    [ ! -f "$model/tokenizer.json" ] && [ ! -f "$model/tokenizer-compat/tokenizer.json" ] &&
    /usr/bin/grep -Eq '"model_type"[[:space:]]*:[[:space:]]*"qwen4_moe(_text)?"' "$model/config.json" 2>/dev/null
}

qwen4_tokenizer_manifest() {
  cat <<'FILES'
33d8fe1cbc49b3320af4afe54b00b9cb14dbf26745e2284fa601bbf46eb958e0 11897 chat_template.jinja
c816d8f77053cf52c4e3f7eca130460b3f6cc72c1eac31bb0251db38a86a75dd 3600846 merges.txt
acfb8b5f1aefe5b6705cb33f4bd82e0525efcd6c26658f26a15397696983262e 13305274 tokenizer.json
316eca8075beddb07a7b31357de252d0a208b9e550d44ec723459e46c8dafda9 8645 tokenizer_config.json
af00aa80af1c7596b813f6f4123ffc70791aeafcf903f66dc5506cf8d93b7b42 6970804 vocab.json
FILES
}

# Status polling uses file sizes only. Verify hashes during setup and before launch.
qwen4_tokenizer_ok() {
  local dir="${1:-$(qwen4_tokenizer_dir)}" check="${2:-full}"
  [ -d "$dir" ] || return 1
  qwen4_tokenizer_manifest | /usr/bin/perl -MDigest::SHA -e '
    my ($dir,$mode)=@ARGV;
    my $count=0;
    while (<STDIN>) {
      my ($hash,$size,$name)=split;
      my $path="$dir/$name";
      exit 1 unless -f $path && -s _ == $size;
      if ($mode eq "full") {
        open my $fh,"<",$path or exit 1;
        exit 1 unless Digest::SHA->new(256)->addfile($fh)->hexdigest eq $hash;
      }
      ++$count;
    }
    exit($count == 5 ? 0 : 1);
  ' -- "$dir" "$check"
}

# Setup alone is allowed to download these data files. Verify the complete
# snapshot before publishing, including on repair of an interrupted download.
qwen4_prepare_tokenizer() (
  umask 077
  local dir stage name hash size base
  qwen4_needs_tokenizer || return 0
  dir="$(qwen4_tokenizer_dir)"
  qwen4_tokenizer_ok "$dir" && return 0
  [ ! -L "$dir" ] && { [ ! -e "$dir" ] || [ -d "$dir" ]; } || return 1
  mkdir -p "${dir%/*}" || return 1
  stage="$(mktemp -d "${dir%/*}/.compat.XXXXXX")" || return 1
  trap 'rm -rf "$stage"' EXIT
  base="https://huggingface.co/Qwen/Qwen4-35B-A3B/resolve/$QWEN4_TOKENIZER_REV/tokenizer-compat"
  while read -r hash size name; do
    curl -q -fsSL --proto '=https' --retry 2 --connect-timeout 15 --max-time 120 \
      --max-filesize "$size" -o "$stage/$name" "$base/$name" || return 1
  done < <(qwen4_tokenizer_manifest)
  qwen4_tokenizer_ok "$stage" || return 1
  if [ -d "$dir" ]; then
    # Keep any unrelated files in an existing snapshot.
    while read -r hash size name; do
      [ ! -d "$dir/$name" ] && mv -f "$stage/$name" "$dir/$name" || return 1
    done < <(qwen4_tokenizer_manifest)
  else
    qwen4_rename "$stage" "$dir" || qwen4_tokenizer_ok "$dir" || return 1
  fi
  qwen4_log "Splash tokenizer-compat: verified $QWEN4_TOKENIZER_REV"
)
