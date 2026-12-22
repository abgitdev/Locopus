# shellcheck shell=bash
# The oMLX app in Applications, for all users or for this one.
qwen4_omlx_app() {
  local dir
  for dir in /Applications "$HOME/Applications"; do
    [ "$dir" != /Applications ] || [ -z "${QWEN4_TEST_PATH:-}" ] || continue
    if [ -x "$dir/oMLX.app/Contents/MacOS/omlx-cli" ]; then printf '%s/oMLX.app' "$dir"; return 0; fi
  done
  return 1
}

# Use the CLI shipped with oMLX. Never modify the standalone app's ~/.omlx profile.
qwen4_omlx_bin() {
  local path line shim="$HOME/.omlx/bin/omlx"
  if path="$(qwen4_omlx_app)"; then printf '%s/Contents/MacOS/omlx-cli' "$path"; return 0; fi
  # The app's own command stays behind when the app is removed: use it only with the app it starts.
  if [ -r "$shim" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      case "$line" in "exec '"*"/omlx-cli'"*) ;; *) continue ;; esac
      path="${line#exec \'}"; path="${path%%\'*}"
      if [ -x "$path" ]; then printf '%s' "$path"; return 0; fi
    done < "$shim"
  fi
  path="$(command -v omlx 2>/dev/null)" && [ "$path" != "$shim" ] && printf '%s' "$path"
}

# Locopus runs oMLX without its menu bar app, which older versions cannot do.
qwen4_omlx_ok() {
  "$1" serve --help 2>/dev/null | grep -q -- '--headless'
}

# This custom Qwen4 tokenizer cannot load with the standard Transformers classes.
qwen4_omlx_needs_code() {
  [ -f "$QWEN4_MODEL_PATH/tokenization_qwen4.py" ] &&
    /usr/bin/grep -q '"tokenization_qwen4[.]Qwen4Tokenizer"' "$QWEN4_MODEL_PATH/tokenizer_config.json" 2>/dev/null
}

# Muse Glimmer has no MTP head and reads all its weights for every token, so it needs its DFlash2 draft.
# Qwen4 and Inkling run about as fast with Lightning MTP.
qwen4_omlx_mode() {
  if [ "$(qwen4_model_family)" = muse ] && qwen4_active_draft_ok; then printf dflash2
  elif [ "$QWEN4_OMLX_MTP" != off ] && [ "$(qwen4_mtp_kind)" = mlx ]; then
    printf '%s' "$QWEN4_OMLX_MTP"
  else printf off; fi
}

# Muse Glimmer's draft comes packed for Splash. Keep one copy in the layout oMLX reads and print its folder.
qwen4_omlx_draft() (
  umask 077
  local dir stage
  qwen4_family_draft || return 1
  dir="$QWEN4_HOME/omlx/draft-${QWEN4_FD_COMMIT:0:8}"
  if [ ! -f "$dir/config.json" ]; then
    rm -rf "${dir%/*}"/draft-*
    mkdir -p "${dir%/*}" && stage="$(mktemp -d "$dir.XXXXXX")" || return 1
    trap 'rm -rf "$stage"' EXIT
    qwen4_log "oMLX: preparing DFlash2 from $(qwen4_active_draft_dir)"
    /usr/bin/perl "$QWEN4_ROOT/lib/omlx-draft.pl" "$(qwen4_active_draft_dir)" "$stage" && mv "$stage" "$dir" || return 1
  fi
  printf '%s' "$dir"
)

# oMLX discovers children of --model-dir. Expose just the selected checkpoint,
# even if its parent contains other MLX models or its own DFlash2 subfolder.
qwen4_omlx_prepare() (
  umask 077
  local trusted=0
  qwen4_omlx_trusted && trusted=1
  local profile="$1" mode="$2" draft="${3:-}" model="${QWEN4_MODEL_PATH%/}" name tmp tokens
  qwen4_valid_omlx_mtp "$mode" || { [ "$mode" = dflash2 ] && [ -d "$draft" ]; } || return 1
  name="${model##*/}"
  [ -n "$name" ] && [[ "$name" != .* ]] || return 1
  mkdir -p "$profile/models" || return 1
  if [ ! -L "$profile/models/$name" ]; then
    ln -s "$model" "$profile/models/$name" || return 1
  fi
  [ "$profile/models/$name" -ef "$model" ] || return 1
  tokens="$(qwen4_ctx_tokens)" || return 1
  tmp="$(mktemp "$profile/.settings.XXXXXX")" || return 1
  trap 'rm -f "$tmp"' EXIT
  /usr/bin/perl -MJSON::PP -MEncode=decode -e '
    my ($name, $alias, $tokens, $mode, $trusted, $draft) = @ARGV;
    my $model = {model_alias=>$alias, max_context_window=>0+$tokens,
      is_pinned=>JSON::PP::true, is_default=>JSON::PP::true,
      mtp_enabled=>($mode =~ /\A(?:off|dflash2)\z/ ? JSON::PP::false : JSON::PP::true),
      trust_remote_code=>($trusted ? JSON::PP::true : JSON::PP::false),
      dflash_enabled=>($mode eq "dflash2" ? JSON::PP::true : JSON::PP::false)};
    $model->{mtp_fixed_depth}=0+$mode if $mode =~ /\A[1-8]\z/;
    $model->{dflash_draft_model}=decode("UTF-8",$draft) if $mode eq "dflash2";
    print encode_json({version=>4,models=>{decode("UTF-8",$name)=>$model}});
  ' -- "$name" "$(qwen4_model_id)" "$tokens" "$mode" "$trusted" "$draft" > "$tmp" &&
    mv "$tmp" "$profile/model_settings.json"
)

# oMLX's own limit falls as other apps open, and on a 32 or 36 GB Mac Muse Glimmer with pictures and DFlash2
# (21.2 GB) then does not load. A fixed limit does not move. Larger Macs have room for it.
qwen4_omlx_guard() {
  if [ -n "$QWEN4_MEMORY_LIMIT_GB" ]; then printf '%s' "$QWEN4_MEMORY_LIMIT_GB"
  elif [ "$(qwen4_model_family)" = muse ] && [ "$(qwen4_ram_gb)" -lt 48 ]; then printf 24; fi
}

qwen4_omlx_speculation() {
  local mode; mode="$(qwen4_omlx_mode)"
  if [ "$mode" = dflash2 ]; then printf dflash2; else printf 'lightning-%s' "$mode"; fi
  if qwen4_omlx_trusted; then printf ',trusted'; fi
  printf ',jobs%s,ram%s' "$QWEN4_OMLX_CONCURRENT" "${QWEN4_MEMORY_LIMIT_GB:-auto}"
}

# /health also returns HTTP 200 after an unsuccessful preload.
qwen4_omlx_state() {
  curl -sS --noproxy '*' --max-time 3 --max-filesize 65536 "$(qwen4_url /health)" 2>/dev/null |
    /usr/bin/perl -MJSON::PP -0777 -e '
      my $s = eval { decode_json(scalar <STDIN>) };
      if (!$s || $s->{status} eq "loading") {print "starting"}
      elsif ($s->{pid} != $ARGV[0]) {print "foreign"}
      elsif ($s->{engine_pool}->{loaded_count}) {print "ready"}
      else {print "failed"}
    ' -- "$1"
}

# Opt in for each model. Revoke on a change of path, processor code or mapping.
qwen4_omlx_fingerprint() {
  [ -d "$QWEN4_MODEL_PATH" ] || return 1
  /usr/bin/perl -MDigest::SHA -MCwd=abs_path -e '
    my $root=abs_path(shift) or exit 1;
    chdir $root or exit 1;
    my $hash=Digest::SHA->new(256);
    $hash->add($root,"\0");
    for my $file (sort glob("*.py *config.json")) {
      next unless -f $file;
      open my $fh,"<",$file or exit 1;
      $hash->add($file,"\0",(-s $fh),"\0")->addfile($fh);
    }
    print $hash->hexdigest;
  ' -- "$QWEN4_MODEL_PATH"
}

qwen4_omlx_trusted() {
  local fingerprint
  [ -n "$QWEN4_OMLX_TRUST" ] && fingerprint="$(qwen4_omlx_fingerprint)" && [ -n "$fingerprint" ] || return 1
  case " $QWEN4_OMLX_TRUST " in *" $fingerprint "*) ;; *) return 1 ;; esac
}

qwen4_omlx_set_trust() {
  local fingerprint kept="" item
  [ "$2" = "$QWEN4_MODEL_PATH" ] && [ -d "$2" ] || return 1
  fingerprint="$(qwen4_omlx_fingerprint)" && [ -n "$fingerprint" ] || return 1
  # One fingerprint for each allowed model, separated by spaces.
  for item in $QWEN4_OMLX_TRUST; do [ "$item" = "$fingerprint" ] || kept="$kept${kept:+ }$item"; done
  case "$1" in
    on) kept="$kept${kept:+ }$fingerprint" ;;
    off) ;;
    *) return 1 ;;
  esac
  qwen4_set_config QWEN4_OMLX_TRUST "$kept"
}
