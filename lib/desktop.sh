# Read-only fields added to status --json. No token, arguments or chat history.
locopus_live_engine_fields() {
  local route=/status
  [ "$1" != omlx ] || route=/v1/models/status
  qwen4_is_llama "$1" && route=/props
  qwen4_engine_json "$route" | /usr/bin/perl -MJSON::PP -0777 -e '
    my $body = eval { decode_json(scalar <STDIN>) };
    exit unless ref($body) eq "HASH";
    my ($context, $vision, %fields);
    if ($ARGV[0] eq "/v1/models/status") {
      my ($model) = grep { ($_->{model_alias} // $_->{id}) eq $ARGV[1] } @{$body->{models} // []};
      exit unless $model;
      $context = $model->{max_context_window};
      $vision = $model->{model_type} eq "vlm" ? JSON::PP::true : JSON::PP::false if $model->{loaded};
    } elsif ($ARGV[0] eq "/status") {
      $context = $body->{capabilities}->{max_context_tokens} // $body->{maximum_context_tokens};
      $vision = $body->{vision};
      my ($generated, $accepted) = @{$body->{metrics} // {}}{qw(drafted_tokens accepted_draft_tokens)};
      my $count = qr/\A[0-9]{1,15}\z/;
      if (defined($generated) && defined($accepted) && $generated =~ $count && $accepted =~ $count && $accepted <= $generated) {
        @fields{qw(dflashGenerated dflashAccepted)} = ($generated + 0, $accepted + 0);
      }
    } else {
      $context = $body->{default_generation_settings}->{n_ctx};
      $vision = $body->{modalities}->{vision};
    }
    $fields{runningVision} = $vision if JSON::PP::is_bool($vision);
    $fields{effectiveContext} = $context + 0 if defined($context) && $context =~ /\A[1-9][0-9]{0,8}\z/;
    print encode_json(\%fields);
  ' -- "$route" "$(qwen4_model_id "$(qwen4_served_model)")"
}

locopus_desktop_fields() {
  local pid rss=0 file folder folders='' sessions='' mode session draft=false mtp=false vision=false projector
  projector="$(qwen4_projector_path)"
  pid="$(qwen4_server_pid)"
  if [ -n "$pid" ]; then
    printf ',"serverPID":%d' "$pid"
    local ctx live
    ctx="$(cat "$QWEN4_HOME/server.context" 2>/dev/null)"
    [ -n "$ctx" ] && qwen4_ctx_tokens "$ctx" >/dev/null && printf ',"runningContext":"%s"' "$ctx"
    live="$(locopus_live_engine_fields "$(qwen4_running_engine)" 2>/dev/null)"
    if [[ "$live" = \{?*\} ]]; then
      printf ',%s' "${live:1:${#live}-2}"
    fi
    if [[ "$live" != *'"effectiveContext":'* ]]; then
      ctx="$(qwen4_effective_context)"
      [ -z "$ctx" ] || printf ',"effectiveContext":%s' "$ctx"
    fi
    if qwen4_projector_changed "$projector"; then printf ',"visionRestartNeeded":true'; fi
    # Include the Splash child engine, not only its Python supervisor.
    rss="$(ps -axo pid=,ppid=,rss= | awk -v root="$pid" '$1==root || $2==root {sum+=$3} END {print sum+0}')"
    [[ $rss =~ ^[0-9]+$ ]] || rss=0
  fi
  . "$QWEN4_ROOT/lib/metrics.sh"
  local metrics kind
  metrics="$(locopus_metrics)" || metrics=""
  if [ -n "$metrics" ]; then
    metrics="$(printf '%s' "$metrics" | sed 's/^{//;s/}$//')"
    printf ',%s' "$metrics"
  else printf ',"speed":null,"samples":[]'; fi
  local speculation llama_available=false splash_available=false splash_supported=false
  speculation="$(cat "$QWEN4_HOME/server.speculation" 2>/dev/null)"
  if [[ "$speculation" =~ ^[a-z0-9,-]+$ ]]; then
    printf ',"runningSpeculation":"%s"' "$speculation"
  fi
  [ -z "$(qwen4_llama_bin)" ] || llama_available=true
  [ -z "$(qwen4_splash_bin)" ] || splash_available=true
  if qwen4_splash_supported; then splash_supported=true; fi
  if [ "$QWEN4_ENGINE" = omlx ] && qwen4_omlx_needs_code; then printf ',"omlxNeedsCode":true'; fi
  if qwen4_needs_tokenizer && ! qwen4_tokenizer_ok "" quick; then
    printf ',"splashTokenizerMissing":true'
  fi
  local omlx_available=false omlx_trusted=false
  qwen4_omlx_bin >/dev/null && omlx_available=true
  qwen4_omlx_trusted && omlx_trusted=true
  printf ',"omlxAvailable":%s,"omlxMTP":"%s","omlxTrusted":%s' "$omlx_available" "$QWEN4_OMLX_MTP" "$omlx_trusted"
  printf ',"omlxConcurrent":%s' "$QWEN4_OMLX_CONCURRENT"
  kind="$(qwen4_mtp_kind)"
  printf ',"mtpKind":"%s","llamaAvailable":%s,"splashAvailable":%s,"splashSupported":%s,"autostopMinutes":"%s"' \
    "$kind" "$llama_available" "$splash_available" "$splash_supported" "$QWEN4_AUTOSTOP_MINUTES"
  qwen4_active_draft_ok && draft=true
  if [ -d "$QWEN4_MODEL_PATH" ] && [ "$(qwen4_model_family)" = muse ]; then printf ',"omlxDFlash":%s' "$draft"; fi
  case "$kind" in embedded|external) mtp=true ;; esac
  if [ -n "$projector" ]; then vision=true
  elif [ -f "$QWEN4_MODEL_PATH" ] && qwen4_projector_unread; then printf ',"visionUnread":true'; fi
  for file in "$QWEN4_HOME"/clients/*; do
    [ -s "$file" ] && [[ ${file##*/} =~ ^[1-9][0-9]*$ ]] || continue
    locopus_window_process "${file##*/}" || continue
    {
      IFS= read -r folder || continue
      IFS= read -r mode || mode=""
    } < "$file"
    [[ $folder == /* ]] || continue
    folder="$(_locopus_json_string "$folder")" || continue
    case "$mode" in inherit|default|plan|acceptEdits|auto|bypassPermissions) mode="$(_locopus_json_string "$mode")" ;; *) mode=null ;; esac
    folders="${folders}${folders:+,}$folder"
    session="$(printf '{"pid":%s,"folder":%s,"launchPermission":%s}' "${file##*/}" "$folder" "$mode")"
    sessions="${sessions}${sessions:+,}$session"
  done
  printf ',"folders":[%s],"sessions":[%s],"rssKB":%s,"draft":%s,"mtp":%s,"vision":%s' \
    "$folders" "$sessions" "$rss" "$draft" "$mtp" "$vision"
  printf ',"highPriority":%s' "$(if [ "$QWEN4_HIGH_PRIORITY" = 1 ]; then echo true; else echo false; fi)"
  printf ',"family":%s' "$(_locopus_json_string "$(qwen4_family_name)")"
  qwen4_splash_fits || printf ',"splashModel":false'
  printf ',"permission":"%s","context":"%s","limit":"%s","mlx":%s' \
    "$QWEN4_PERMISSION_MODE" "$QWEN4_MAX_CONTEXT" "${QWEN4_MEMORY_LIMIT_GB:-auto}" \
    "$(if [ -d "$QWEN4_MODEL_PATH" ]; then echo true; else echo false; fi)"
}

# Import only validated preferences. Preserve credentials, model and unlisted keys.
locopus_restore() {
  local port="$1" engine="$2" mode="$3" context="$4" limit="$5" folder tmp
  local depth="" jobs=""
  shift 5 || return 1
  if [ "${1:-}" = --omlx-mtp ]; then
    qwen4_valid_omlx_mtp "${2:-}" || return 1
    depth="$2"; shift 2
  fi
  if [ "${1:-}" = --omlx-concurrent ]; then
    [[ "${2:-}" =~ ^[1-8]$ ]] || return 1
    jobs="$2"; shift 2
  fi
  [ "$#" -le 10 ] && [ -z "$(qwen4_server_pid)" ] && [ "$(qwen4_windows_count)" = 0 ] || return 1
  [[ $port =~ ^[1-9][0-9]{3,4}$ ]] && [ "$port" -ge 1024 ] && [ "$port" -le 65535 ] || return 1
  [ -z "$(qwen4_port_owner "$port")" ] || return 1
  case "$engine" in
    omlx) [ -d "$QWEN4_MODEL_PATH" ] && qwen4_omlx_bin >/dev/null || return 1 ;;
    splash) qwen4_splash_supported && qwen4_splash_fits || return 1 ;;
    llama|mtp)
      [ -f "$QWEN4_MODEL_PATH" ] && [ -n "$(qwen4_llama_bin)" ] || return 1
      [ "$engine" = llama ] || qwen4_can_mtp || return 1 ;;
    *) return 1 ;;
  esac
  case "$mode" in inherit|default|plan|acceptEdits|auto) ;; *) return 1 ;; esac
  [ -n "$context" ] && qwen4_ctx_tokens "$context" >/dev/null || return 1
  case "$limit" in
    auto) limit="" ;;
    [1-9][0-9]|[1-9][0-9][0-9]) [ "$limit" -ge 12 ] && [ "$limit" -le "$(qwen4_memory_max)" ] || return 1 ;;
    *) return 1 ;;
  esac
  for folder in "$@"; do [[ $folder == /* && $folder != *$'\n'* ]] || return 1; done
  [ -f "$QWEN4_CONFIG" ] && [ ! -L "$QWEN4_CONFIG" ] && [ ! -L "$QWEN4_RECENT" ] || return 1
  tmp="$(mktemp -d "$QWEN4_HOME/restore.XXXXXX")" || return 1
  (
    umask 077
    trap 'find "$tmp" -depth -delete' EXIT
    cp "$QWEN4_CONFIG" "$tmp/original" || exit 1
    local QWEN4_CONFIG="$tmp/config"
    cp "$tmp/original" "$QWEN4_CONFIG" || exit 1
    qwen4_set_config QWEN4_PORT "$port" && qwen4_set_config QWEN4_ENGINE "$engine" &&
      qwen4_set_config QWEN4_PERMISSION_MODE "$mode" && qwen4_set_config QWEN4_MAX_CONTEXT "$context" &&
      qwen4_set_config QWEN4_MEMORY_LIMIT_GB "$limit" || exit 1
    if [ -n "$jobs" ]; then qwen4_set_config QWEN4_OMLX_CONCURRENT "$jobs" || exit 1; fi
    if [ -n "$depth" ]; then qwen4_set_config QWEN4_OMLX_MTP "$depth" || exit 1; fi
    printf '%s\n' "$@" > "$tmp/recent" || exit 1
    mv "$tmp/config" "$QWEN4_HOME/config.env" || exit 1
    mv "$tmp/recent" "$QWEN4_RECENT" || { mv "$tmp/original" "$QWEN4_HOME/config.env"; exit 1; }
  )
}
