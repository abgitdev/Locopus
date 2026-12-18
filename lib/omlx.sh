# shellcheck shell=bash
# Use the CLI shipped with oMLX. Never modify the standalone app's ~/.omlx profile.
qwen4_omlx_bin() {
  local path
  if [ -z "${QWEN4_TEST_PATH:-}" ]; then
    for path in /Applications/oMLX.app/Contents/MacOS/omlx-cli \
        "$HOME/Applications/oMLX.app/Contents/MacOS/omlx-cli" "$HOME/.omlx/bin/omlx"; do
      if [ -x "$path" ] && [ -f "$path" ]; then printf '%s' "$path"; return 0; fi
    done
  fi
  command -v omlx 2>/dev/null
}

# This custom Qwen4 tokenizer cannot load with the standard Transformers classes.
qwen4_omlx_needs_code() {
  [ -f "$QWEN4_MODEL_PATH/tokenization_qwen4.py" ] &&
    /usr/bin/grep -q '"tokenization_qwen4[.]Qwen4Tokenizer"' "$QWEN4_MODEL_PATH/tokenizer_config.json" 2>/dev/null
}

qwen4_omlx_mode() {
  if [ "$QWEN4_OMLX_MTP" != off ] && [ "$(qwen4_mtp_kind)" = mlx ]; then
    printf '%s' "$QWEN4_OMLX_MTP"
  else printf off; fi
}

# oMLX discovers children of --model-dir. Expose just the selected checkpoint,
# even if its parent contains other MLX models or its own DFlash2 subfolder.
qwen4_omlx_prepare() (
  umask 077
  local trusted=0
  qwen4_omlx_trusted && trusted=1
  local profile="$1" mode="$2" model="${QWEN4_MODEL_PATH%/}" name tmp tokens
  qwen4_valid_omlx_mtp "$mode" || return 1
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
    my ($name, $alias, $tokens, $mode, $trusted) = @ARGV;
    my $model = {model_alias=>$alias, max_context_window=>0+$tokens,
      is_pinned=>JSON::PP::true, is_default=>JSON::PP::true,
      mtp_enabled=>($mode eq "off" ? JSON::PP::false : JSON::PP::true),
      trust_remote_code=>($trusted ? JSON::PP::true : JSON::PP::false),
      dflash_enabled=>JSON::PP::false};
    $model->{mtp_fixed_depth}=0+$mode if $mode =~ /\A[1-8]\z/;
    print encode_json({version=>4,models=>{decode("UTF-8",$name)=>$model}});
  ' -- "$name" "$QWEN4_MODEL_ID" "$tokens" "$mode" "$trusted" > "$tmp" &&
    mv "$tmp" "$profile/model_settings.json"
)

qwen4_omlx_speculation() {
  printf 'lightning-%s' "$(qwen4_omlx_mode)"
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

# Opt in for this model only. Revoke on a change of path, processor code or mapping.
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
  [ -n "$QWEN4_OMLX_TRUST" ] && [ "$QWEN4_OMLX_TRUST" = "$(qwen4_omlx_fingerprint)" ]
}

qwen4_omlx_set_trust() {
  local fingerprint=""
  [ "$2" = "$QWEN4_MODEL_PATH" ] && [ -d "$2" ] || return 1
  case "$1" in
    on) fingerprint="$(qwen4_omlx_fingerprint)" && [ -n "$fingerprint" ] || return 1 ;;
    off) ;;
    *) return 1 ;;
  esac
  qwen4_set_config QWEN4_OMLX_TRUST "$fingerprint"
}
