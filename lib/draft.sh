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

# Setup searches every drive. A model change looks only in the folders around the model, to stay quick.
qwen4_nearby_draft() {
  local name="$1" check="$2" parent base dir
  parent="$(dirname "$QWEN4_MODEL_PATH")"
  for base in "$parent" "$(dirname "$parent")"; do
    # Never walk all drives or the home folder: macOS would ask for access to Documents and others.
    case "$base" in /|/Volumes|/Users|"$HOME") continue ;; esac
    for dir in "$base/$name" "$base"/*/"$name"; do
      "$check" "$dir" && { printf '%s' "$dir"; return 0; }
    done
  done
  return 1
}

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
    if ! qwen4_draft_ok "$source" && ! qwen4_draft_ok "$shared" && qwen4_is_qwen4; then
      source="$(qwen4_nearby_draft Qwen4-35B-A3B-DFlash2 qwen4_draft_ok)"
    fi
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

# Muse Glimmer 1.5 and Inkling 2 Mini have their own Splash drafts (Splash install/families.py);
# Qwen4 models keep the DFlash2 draft above. Muse's packed INT4 assistant needs Splash 1.9.1.
# Sets the draft of the model's family; 1 when the family has none of its own.
qwen4_family_draft() {
  qwen4_family_compute "$@"
  case "$QWEN4_FAMILY_VALUE" in
    muse)
      QWEN4_FD_REPO=meta-models/Muse-Glimmer-1.5-30B-INT4-assistant QWEN4_FD_COMMIT=1966a87abdb368b106ae19d1382667ecf6d0b928
      QWEN4_FD_NAME=Muse-Glimmer-1.5-30B-INT4-assistant QWEN4_FD_SPLASH_MIN=1.9.1 QWEN4_FD_KEY=QWEN4_MUSE_DRAFT_DIR ;;
    inkling)
      QWEN4_FD_REPO=incoai/Inkling-2-Mini-DFlash2 QWEN4_FD_COMMIT=4f9088ea66c21f2b99ed657d1941c306b03e84d2
      QWEN4_FD_NAME=Inkling-2-Mini-DFlash2 QWEN4_FD_SPLASH_MIN="" QWEN4_FD_KEY=QWEN4_INKLING_DRAFT_DIR ;;
    *) return 1 ;;
  esac
}
qwen4_family_draft_manifest() {
  qwen4_family_draft || return 1
  case "$QWEN4_FD_NAME" in
    Muse-*) cat <<'FILES'
f513e471699003d152b5bebebe8c79eae13847deb014818500339fa0d6b6cf34 1356 config.json
65247c973f2469b9766c89d3792a57f58977aef0231b0509dab86810ba5d962e 1750416504 model.safetensors
7878963f57d684a9d35d4f8685e4af302aa9bdbf9f814bc0b403348ee5af37a4 10047 model.safetensors.index.json
825d068c2cc2506fb5ad0335a963bf6013ee655392c0dea5016e8aa65359714d 1503 packed_quant_config.json
FILES
      ;;
    Inkling-*) cat <<'FILES'
d094e435eb939e01fca6297f637c5af35e3da4b552f8e1ab0a181cd278a1cefa 1311 config.json
217980ab00d116693fa5946df7bbfd967caf5fac1f529afd541fbd470ddb54ee 989975616 model.safetensors
FILES
      ;;
  esac
}
# Its size for messages, in GB with the shell language's decimal separator.
qwen4_family_draft_gb() {
  qwen4_family_draft_manifest | awk -v ru="${LOCOPUS_SHELL_LANGUAGE:-}" \
    '{ s += $2 } END { v = sprintf("%.1f", s / 1e9); if (ru == "ru") sub(/\./, ",", v); print v }'
}

# Print a string value from a GGUF header without reading weights.
qwen4_gguf_string() {
  /usr/bin/perl -e '
    use strict;
    my ($file, $wanted) = @ARGV;
    open my $fh, "<:raw", $file or exit 2;
    my $end = -s $fh;
    my $offset = 0;
    sub take {
      my ($n) = @_;
      exit 2 if $n > $end - $offset;
      $offset += $n;
      read($fh, my $b, $n) == $n or exit 2;
      return $b;
    }
    sub skip {
      my ($n) = @_;
      if ($n <= 4096) { take($n); return }
      exit 2 if $n > $end - $offset;
      $offset += $n;
      seek($fh, $offset, 0) or exit 2;
    }
    sub u32 { unpack "V", take(4) }
    sub u64 { unpack "Q<", take(8) }
    take(4) eq "GGUF" or exit 2;
    my $version = u32();
    exit 2 unless $version == 2 || $version == 3;
    u64();
    my $count = u64();
    my @sizes = (1,1,2,2,4,4,4,1,0,0,8,8,8);
    while ($count-- > 0) {
      my $length = u64();
      exit 2 if $length == 0 || $length > 65535;
      my $key = take($length);
      my $type = u32();
      if ($type == 8) {
        my $size = u64();
        if ($key eq $wanted) {
          exit 2 if $size > 4096;
          print take($size);
          exit 0;
        }
        skip($size);
        next;
      }
      my $items = 1;
      if ($type == 9) {
        $type = u32(); $items = u64();
        if ($type == 8) {
          exit 2 if $items > int(($end - $offset) / 8);
          while ($items-- > 0) { skip(u64()) }
          next;
        }
      }
      exit 2 unless $sizes[$type] && $items <= int(($end - $offset) / $sizes[$type]);
      skip($sizes[$type] * $items);
    }
    exit 1;
  ' "$1" "$2" 2>/dev/null
}

qwen4_mlx_model_type() {
  /usr/bin/perl -MJSON::PP -e '
    open my $fh, "<:raw", "$ARGV[0]/config.json" or exit 2;
    exit 2 if -s $fh > 1024 * 1024;
    local $/;
    my $config = eval { decode_json(scalar <$fh>) } or exit 2;
    my $type = $config->{model_type} // "";
    $type = $config->{text_config}{model_type} // $type
      if $type !~ /^muse/ && ref($config->{text_config}) eq "HASH";
    print $type;
  ' "$1" 2>/dev/null
}

# muse for Muse Glimmer, inkling for Inkling 2, qwen4 or other, by architecture (or name while the drive is away).
# The result is kept per model path in the calling shell; command substitutions recompute it.
qwen4_family_compute() {
  local model="${1:-$QWEN4_MODEL_PATH}" value="" name
  [ "$model" = "${QWEN4_FAMILY_MODEL-}" ] && [ -n "${QWEN4_FAMILY_VALUE-}" ] && return 0
  if [ -d "$model" ]; then value="$(qwen4_mlx_model_type "$model")"
  elif [ -f "$model" ]; then value="$(qwen4_gguf_string "$model" general.architecture)"
  fi
  case "$value" in
    muse_glimmer*|muse-glimmer*) value=muse ;;
    inkling2*) value=inkling ;;
    '')
      name="$(printf '%s' "${model##*/}" | tr '[:upper:]' '[:lower:]')"
      case "$name" in
        *muse*glimmer*) value=muse ;; *inkling*) value=inkling ;; *qwen4*) value=qwen4 ;;
        *) if [ -z "$model" ] || [ -e "$model" ]; then value=qwen4; else value=other; fi ;;
      esac ;;
    qwen4*) value=qwen4 ;;
    *) value=other ;;
  esac
  QWEN4_FAMILY_MODEL="$model"; QWEN4_FAMILY_VALUE="$value"
}
qwen4_model_family() { qwen4_family_compute "$@"; printf '%s' "$QWEN4_FAMILY_VALUE"; }
qwen4_is_qwen4() { qwen4_family_compute "$@"; [ "$QWEN4_FAMILY_VALUE" = qwen4 ]; }
qwen4_family_name() {
  qwen4_family_compute "${1:-$(qwen4_served_model)}"
  case "$QWEN4_FAMILY_VALUE" in
    muse) printf 'Muse Glimmer' ;; inkling) printf 'Inkling 2' ;; qwen4) printf 'Qwen4' ;;
    # Any other model goes by its file or folder name. In the Hugging Face cache the folder is a commit number.
    *) printf '%s' "$QWEN4_FAMILY_MODEL" |
         sed -E 's#/snapshots/[0-9a-f]+$##; s#.*/##; s/^models--.+--//; s/\.[Gg][Gg][Uu][Ff]$//; s/-[0-9]{5}-of-[0-9]{5}$//' ;;
  esac
}
# Splash needs a draft made for the model, and Locopus knows drafts for the named families only.
# A model on a disconnected drive cannot be judged.
QWEN4_NO_SPLASH_TEXT='Locopus has no DFlash2 for this model yet, so Splash cannot run it. Choose oMLX for MLX or llama.cpp for GGUF.'
qwen4_splash_fits() { [ "$(qwen4_model_family "$@")" != other ] || [ ! -e "${1:-$QWEN4_MODEL_PATH}" ]; }

# The model the engine serves, or the configured one while none was started.
qwen4_served_model() {
  local model; model="$(cat "$QWEN4_HOME/server.model" 2>/dev/null)"
  printf '%s' "${model:-$QWEN4_MODEL_PATH}"
}

# The API name of a model: every family but Qwen4 gets its own unless the name was customized.
qwen4_model_id() {
  qwen4_family_compute "$@"
  case "$QWEN4_MODEL_ID:$QWEN4_FAMILY_VALUE" in
    local/qwen4:muse) printf 'local/muse-glimmer' ;;
    local/qwen4:inkling) printf 'local/inkling-2' ;;
    local/qwen4:other)
      printf 'local/%s' "$(qwen4_family_name "${1:-$QWEN4_MODEL_PATH}" | LC_ALL=C tr '[:upper:]' '[:lower:]' |
        LC_ALL=C tr -cs 'a-z0-9._-' - | cut -c1-64)" ;;
    *) printf '%s' "$QWEN4_MODEL_ID" ;;
  esac
}

# Check sizes always, hashes only with "full": status polling stays cheap.
qwen4_family_draft_ok() {
  local dir="$1" check="${2:-quick}" files
  [ -n "$dir" ] && [ -d "$dir" ] && files="$(qwen4_family_draft_manifest)" || return 1
  printf '%s\n' "$files" | /usr/bin/perl -MDigest::SHA -e '
    my ($dir, $mode) = @ARGV;
    while (<STDIN>) {
      my ($hash, $size, $name) = split;
      my $path = "$dir/$name";
      exit 1 unless -f $path && ! -l $path && -s _ == $size;
      if ($mode eq "full") {
        open my $fh, "<", $path or exit 1;
        exit 1 unless Digest::SHA->new(256)->addfile($fh)->hexdigest eq $hash;
      }
    }
    exit 0;
  ' -- "$dir" "$check"
}

# The draft lives beside the model, where large files already are.
qwen4_family_default_draft_dir() {
  qwen4_family_draft || return 1
  if [ -n "${QWEN4_STORE:-}" ]; then printf '%s/%s' "$QWEN4_STORE" "$QWEN4_FD_NAME"
  elif [ -n "$QWEN4_MODEL_PATH" ]; then printf '%s/%s' "$(dirname "$QWEN4_MODEL_PATH")" "$QWEN4_FD_NAME"
  else printf '%s/Models/%s' "$HOME" "$QWEN4_FD_NAME"; fi
}

qwen4_family_draft_dir() {
  local dir saved
  qwen4_family_draft || return 1
  saved="${!QWEN4_FD_KEY:-}"
  for dir in "$saved" "$(qwen4_family_default_draft_dir)" "$HOME/Models/$QWEN4_FD_NAME"; do
    [ -n "$dir" ] && qwen4_family_draft_ok "$dir" && { printf '%s' "$dir"; return 0; }
  done
  printf '%s' "${saved:-$(qwen4_family_default_draft_dir)}"
}

qwen4_active_draft_dir() {
  qwen4_family_draft_dir || printf '%s' "$QWEN4_DRAFT_DIR"
}

qwen4_active_draft_ok() {
  if qwen4_family_draft; then qwen4_family_draft_ok "$(qwen4_family_draft_dir)"
  else qwen4_draft_ok "$QWEN4_DRAFT_DIR"; fi
}

# 0 when the Splash in use is at least the given version.
qwen4_splash_at_least() {
  local bin version
  bin="$(qwen4_splash_bin)" && [ -n "$bin" ] || return 1
  version="$("$bin" --version 2>/dev/null | head -1)"
  /usr/bin/perl -e '
    my ($have, $need) = @ARGV;
    $have =~ /(\d+(?:\.\d+)*)/ or exit 1;
    my @a = split /\./, $1; my @b = split /\./, $need;
    for my $i (0 .. 2) { my ($x, $y) = ($a[$i] // 0, $b[$i] // 0); exit 0 if $x > $y; exit 1 if $x < $y }
    exit 0;
  ' "$version" "$1"
}

# Fetch one verified file set into an empty directory; the large file resumes after an interruption.
qwen4_family_draft_download() {
  local dir="$1" base hash size name part
  qwen4_family_draft || return 1
  base="https://huggingface.co/$QWEN4_FD_REPO/resolve/$QWEN4_FD_COMMIT"
  mkdir -p "$dir" || return 1
  qwen4_log "$(printf 'draft: downloading %s@%s to %s' "$QWEN4_FD_REPO" "$QWEN4_FD_COMMIT" "$dir")"
  while read -r hash size name; do
    part="$dir/$name.part"
    if [ "$size" -gt 1048576 ]; then
      curl -q -fL --proto '=https' --retry 5 --retry-delay 3 -C - --progress-bar -o "$part" "$base/$name" ||
        { qwen4_warn "$(locopus_text 'The draft model download was interrupted. Retry setup.')"; return 1; }
      locopus_printf 'Checking the checksum…\n'
    else
      curl -q -fsSL --proto '=https' --retry 3 --max-time 60 --max-filesize "$size" -o "$part" "$base/$name" ||
        { qwen4_warn "$(locopus_text 'Could not download the draft model. Check your connection and retry setup.')"; return 1; }
    fi
    if [ "$(stat -f %z "$part")" != "$size" ] || [ "$(/usr/bin/shasum -a 256 "$part" | awk '{print $1}')" != "$hash" ]; then
      rm -f "$part"
      qwen4_warn "$(locopus_text 'The draft model checksum did not match. Retry setup.')"
      return 1
    fi
    mv "$part" "$dir/$name" || return 1
  done < <(qwen4_family_draft_manifest)
  qwen4_log 'draft: SHA-256 verified'
}

# A verified copy on this Mac or a connected drive saves the download.
qwen4_find_family_draft() {
  local roots=() v r rest dir out
  qwen4_family_draft || return 1
  if [ -n "${QWEN4_TEST_SEARCH_ROOTS:-}" ]; then
    rest="$QWEN4_TEST_SEARCH_ROOTS:"
    while [ -n "$rest" ]; do r="${rest%%:*}"; rest="${rest#*:}"; [ -n "$r" ] && roots+=("$r"); done
  elif [ -z "${QWEN4_TEST_PATH:-}" ]; then
    for r in Models Downloads Documents Desktop AI LLM; do [ -d "$HOME/$r" ] && roots+=("$HOME/$r"); done
    for v in /Volumes/*; do
      [ -d "$v" ] && [ ! -L "$v" ] || continue
      case "${v#/Volumes/}" in "Macintosh HD"|"Macintosh HD - Data"|Recovery) continue ;; esac
      roots+=("$v")
    done
  fi
  [ "${#roots[@]}" -gt 0 ] || return 1
  # Limit searches on slow network volumes to two minutes.
  out="$(/usr/bin/perl -e 'alarm shift; exec @ARGV' 120 /usr/bin/find "${roots[@]}" -maxdepth 6 \
    \( -name '.*' -prune \) -o \( -type d -name "$QWEN4_FD_NAME" -print -prune \) 2>/dev/null)"
  while IFS= read -r dir; do
    [ -n "$dir" ] && qwen4_family_draft_ok "$dir" && { printf '%s' "$dir"; return 0; }
  done <<< "$out"
  return 1
}
