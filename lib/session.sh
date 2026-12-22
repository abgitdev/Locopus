# shellcheck shell=bash

qwen4_claude_bin() {
  if command -v claude >/dev/null 2>&1; then command -v claude
  elif [ -x "$HOME/.local/bin/claude" ]; then printf '%s' "$HOME/.local/bin/claude"
  fi
}

# Use a separate Claude Code configuration so local sessions cannot change the user’s regular configuration.
qwen4_prepare_claude_config() {
  local dir="$QWEN4_CLAUDE_CONFIG_DIR"
  mkdir -p "$dir"
  chmod 700 "$dir"
  if [ ! -f "$dir/.claude.json" ]; then
    # Skip account onboarding when the local endpoint uses a Locopus key.
    printf '{\n  "hasCompletedOnboarding": true,\n  "theme": "dark"\n}\n' > "$dir/.claude.json"
    chmod 600 "$dir/.claude.json"
  fi
  local settings="$dir/settings.json" tmp
  # Older Locopus versions generated this exact file. A customized profile belongs to the user.
  if [ -f "$settings" ] && [ ! -L "$settings" ] && cmp -s "$settings" - <<'JSON'
{
  "permissions": {
    "deny": ["WebSearch"]
  },
  "autoUpdates": false
}
JSON
  then
    tmp="$(mktemp "$dir/.settings.XXXXXX")" || return 1
    if ! { printf '{}\n' > "$tmp" && mv -f "$tmp" "$settings"; }; then
      rm -f "$tmp"
      return 1
    fi
  fi
}

# Only local provider compatibility and explicit choices belong to Locopus.
qwen4_run_claude() {
  local ctx="$1" claude claude_dir model
  shift
  claude="$(qwen4_claude_bin)"
  [ -n "$claude" ] || { locopus_printf 'Claude Code is missing. Open Locopus setup.\n' >&2; return $QWEN4_E_NOCLAUDE; }
  claude_dir="$(dirname "$claude")"
  qwen4_prepare_claude_config || return 1
  model="$(qwen4_model_id "$(qwen4_served_model)")"

  local pmode="$QWEN4_PERMISSION_MODE"
  local extra=() permission_args=()
  [ "$QWEN4_ALLOW_WEBFETCH" != 0 ] || extra+=(CLAUDE_CODE_DISABLE_WEB_FETCH=1)

  # Replace inherited provider and cloud authentication variables. Preserve Claude Code preferences.
  local common=() v
  for v in $(compgen -e | grep -E '^(ANTHROPIC_|CLAUDE_CODE_OAUTH_)'); do common+=(-u "$v"); done
  # LaunchServices can carry NO_COLOR from the calling shell into a color-capable Terminal window.
  if [ "${locopus_terminal_session:-0}" = 1 ] && [ -n "${NO_COLOR:-}" ] &&
     [ "${TERM_PROGRAM:-}" = Apple_Terminal ] && [ -t 1 ] &&
     [ "$(tput colors 2>/dev/null)" -ge 8 ] 2>/dev/null; then
    common+=(-u NO_COLOR)
  fi
  common+=(
    PATH="$claude_dir:$PATH"
    CLAUDE_CONFIG_DIR="$QWEN4_CLAUDE_CONFIG_DIR"
    ANTHROPIC_DEFAULT_FABLE_MODEL="$model"
    CLAUDE_CODE_SUBAGENT_MODEL="$model"
    DISABLE_AUTOUPDATER="${DISABLE_AUTOUPDATER-1}"
    DISABLE_TELEMETRY="${DISABLE_TELEMETRY-1}"
    DISABLE_ERROR_REPORTING="${DISABLE_ERROR_REPORTING-1}"
    API_TIMEOUT_MS="${API_TIMEOUT_MS:-3600000}"
    # Bypass any proxy when connecting to the loopback model endpoint.
    NO_PROXY="127.0.0.1,localhost,::1${NO_PROXY:+,$NO_PROXY}"
    no_proxy="127.0.0.1,localhost,::1${no_proxy:+,$no_proxy}"
  )
  [ -n "$QWEN4_API_KEY" ] || { locopus_printf 'The local access key is missing. Open Locopus setup.\n' >&2; return 1; }

  # Recent versions call the default interactive mode manual.
  if [ "$pmode" = default ] && env "${common[@]}" "$claude" --help </dev/null 2>/dev/null | grep -A4 -- '--permission-mode' | grep -q '"manual"'; then
    pmode=manual
  fi
  if [ "$pmode" != inherit ]; then permission_args=(--permission-mode "$pmode"); fi
  local settings=() reason no_auto=""
  reason="$(qwen4_no_pictures)" || reason=""
  qwen4_wants_auto "$pmode" || no_auto=1
  if [ -n "$reason$no_auto" ]; then
    settings=(--settings "$(/usr/bin/perl -MJSON::PP -e '
      my ($script, $reason, $no_auto) = @ARGV;
      my %settings;
      $settings{disableAutoMode} = "disable" if $no_auto;
      if (length $reason) {
        my @quoted = map { s/\x27/\x27\\\x27\x27/gr } $script, $reason;
        my $hook = {type => "command", command => "/usr/bin/perl \x27$quoted[0]\x27 \x27$quoted[1]\x27"};
        $settings{hooks} = {UserPromptSubmit => [{hooks => [$hook]}], PreToolUse => [{matcher => "Read", hooks => [$hook]}]};
      }
      print JSON::PP->new->latin1->canonical->encode(\%settings);
    ' -- "$QWEN4_ROOT/lib/no-pictures.pl" "$reason" "$no_auto")")
  fi
  env "${common[@]}" ${extra[@]+"${extra[@]}"} \
    ANTHROPIC_BASE_URL="$(qwen4_url '')" \
    ANTHROPIC_AUTH_TOKEN="$QWEN4_API_KEY" \
    ANTHROPIC_MODEL="$model" \
    ANTHROPIC_DEFAULT_OPUS_MODEL="$model" \
    ANTHROPIC_DEFAULT_SONNET_MODEL="$model" \
    ANTHROPIC_DEFAULT_HAIKU_MODEL="$model" \
    ANTHROPIC_SMALL_FAST_MODEL="$model" \
    CLAUDE_CODE_MAX_CONTEXT_TOKENS="$ctx" \
    CLAUDE_CODE_USE_BEDROCK=0 CLAUDE_CODE_USE_VERTEX=0 CLAUDE_CODE_USE_FOUNDRY=0 \
    CLAUDE_CODE_USE_MANTLE=0 CLAUDE_CODE_USE_ANTHROPIC_AWS=0 CLAUDE_CODE_USE_ANTHROPIC_GOOGLE_CLOUD=0 \
    CLAUDE_CODE_AUTO_MODE_SERVER="${CLAUDE_CODE_AUTO_MODE_SERVER-0}" \
    "$claude" --model "$model" ${permission_args[@]+"${permission_args[@]}"} ${settings[@]+"${settings[@]}"} "$@"
}

# Since 2.1.283 Claude Code starts in auto mode when nothing else is set. Auto mode, and plan mode while auto is
# available, send every command to the model for a safety check with a fixed 60-second limit. A local model
# cannot read that long request in time, so each command waits a minute and is then refused.
# Auto stays only where the user chose it: in Locopus or in this Claude Code profile.
qwen4_wants_auto() {
  case "$1" in
    auto) return 0 ;;
    inherit) /usr/bin/perl -MJSON::PP -e '
      open my $file, "<", $ARGV[0] or exit 1;
      my $s = eval { local $/; decode_json(<$file>) };
      exit !(ref $s eq "HASH" && ref $s->{permissions} eq "HASH" && ($s->{permissions}{defaultMode} // "") eq "auto");
    ' -- "$QWEN4_CLAUDE_CONFIG_DIR/settings.json" 2>/dev/null ;;
    *) return 1 ;;
  esac
}

# Why the running GGUF model cannot see pictures; nothing when it can or when the engine decides itself.
qwen4_no_pictures() {
  [ -f "$(qwen4_served_model)" ] && [ -f "$QWEN4_PROJECTORFILE" ] && [ ! -s "$QWEN4_PROJECTORFILE" ] || return 0
  if qwen4_projector_unread; then
    if qwen4_splash_supported; then
      locopus_text 'llama.cpp cannot read Muse Glimmer pictures yet. For pictures, choose Splash under Model and engine.'
    else
      locopus_text 'llama.cpp cannot read Muse Glimmer pictures yet. For pictures, use an MLX model in oMLX.'
    fi
  else
    locopus_printf '%s runs as text only. For images, place its matching projector beside the model.' "$(qwen4_family_name)"
  fi
}

# Each client registers its PID until the session exits.
qwen4_client_register() {
  mkdir -p "$QWEN4_HOME/clients"
  (umask 077; printf '%s\n' "$PWD" "$QWEN4_PERMISSION_MODE" > "$QWEN4_HOME/clients/$$")
  trap 'qwen4_unlock; qwen4_client_unregister' EXIT
  # Leave SIGINT available to Claude Code; clear the registration on exit or Terminal hangup.
  trap 'qwen4_client_unregister; exit 129' HUP
  # A successful TERM exit lets Terminal close the tab under its usual shell-exit preferences.
  trap 'qwen4_client_unregister; exit 0' TERM
}
qwen4_client_unregister() { rm -f "$QWEN4_HOME/clients/$$"; }

# A PID left behind by a crash or a restart of the Mac may belong to another program now.
locopus_client_process() {
  ps -ww -p "$1" -o command= 2>/dev/null |
    grep -Eq '(^|/|[[:space:]])(locopus|qwen4) (session|run|claude)([[:space:]]|$)'
}

locopus_window_process() {
  ps -ww -p "$1" -o command= 2>/dev/null |
    grep -Eq '(^|/|[[:space:]])(locopus|qwen4) session([[:space:]]|$)'
}

qwen4_close_windows() {
  local f pid n=0
  for f in "$QWEN4_HOME"/clients/*; do
    [ -f "$f" ] || continue
    pid="${f##*/}"
    case "$pid" in ''|*[!0-9]*) continue ;; esac
    if locopus_window_process "$pid"; then
      pkill -TERM -P "$pid" 2>/dev/null
      kill -TERM "$pid" 2>/dev/null
      n=$((n + 1))
    fi
  done
  qwen4_log "$(printf 'closed Claude windows: %s' "$n")"
  printf '%s' "$n"
}

qwen4_windows_count() {
  local f n=0
  for f in "$QWEN4_HOME"/clients/*; do
    [ -f "$f" ] || continue
    [[ "${f##*/}" =~ ^[1-9][0-9]*$ ]] && locopus_window_process "${f##*/}" && n=$((n + 1))
  done
  printf '%s' "$n"
}

# TTY lets Terminal find the original tab even after the app is hidden or the window minimized.
qwen4_window_ttys() {
  local file pid folder tty
  for file in "$QWEN4_HOME"/clients/*; do
    [ -f "$file" ] || continue
    pid="${file##*/}"
    [[ "$pid" =~ ^[0-9]+$ ]] || continue
    IFS= read -r folder < "$file" || continue
    [ -z "$1" ] || [ "$1" = "$folder" ] || continue
    locopus_window_process "$pid" || continue
    tty="$(ps -p "$pid" -o tty= 2>/dev/null | tr -d '[:space:]')"
    [[ "$tty" =~ ^ttys[0-9a-zA-Z]+$ ]] && printf '/dev/%s\n' "$tty"
  done
  return 0
}

qwen4_clients_count() {
  local f n=0 pid
  for f in "$QWEN4_HOME"/clients/*; do
    [ -f "$f" ] || continue
    pid="${f##*/}"
    case "$pid" in ''|*[!0-9]*) rm -f "$f"; continue ;; esac
    if locopus_client_process "$pid"; then n=$((n + 1)); else rm -f "$f"; fi
  done
  printf '%s' "$n"
}

qwen4_recent_add() {
  local dir="$1" tmp
  mkdir -p "$QWEN4_HOME"
  tmp="$QWEN4_RECENT.tmp.$$"
  { printf '%s\n' "$dir"; [ -f "$QWEN4_RECENT" ] && grep -vxF -- "$dir" "$QWEN4_RECENT"; } | head -n 10 > "$tmp"
  mv "$tmp" "$QWEN4_RECENT"
}

qwen4_recent_list() {
  [ -f "$QWEN4_RECENT" ] || return 0
  local d
  while IFS= read -r d; do [ -n "$d" ] && [ -d "$d" ] && printf '%s\n' "$d"; done < "$QWEN4_RECENT"
  return 0  # A missing recent folder is not a list error.
}

# Opening a .command file avoids requiring Terminal automation permission to create a new window.
qwen4_open_terminal() {
  # Bash 3.2 can split a UTF-8 sequence when %q quotes multibyte paths.
  local LC_ALL=C dir="$1" f a extra=""
  shift
  [[ "$dir" != *$'\n'* ]] || { locopus_printf 'The folder name contains a newline. Rename it and try again.\n' >&2; return 1; }
  for a in "$@"; do extra="$extra $(printf '%q' "$a")"; done
  [ -d "$dir" ] || { locopus_printf 'Folder not found: %s\n' "$dir" >&2; return 1; }
  [ ! -L "$QWEN4_SESSIONS_DIR" ] && mkdir -p "$QWEN4_SESSIONS_DIR" || return 1
  find "$QWEN4_SESSIONS_DIR" -name '*.command' -mtime +1 -delete 2>/dev/null
  f="$QWEN4_SESSIONS_DIR/locopus-$(date +%Y%m%d-%H%M%S)-$$.command"
  {
    printf '#!/bin/bash\n'
    printf '# Locopus Terminal session for a local model\n'
    printf 'export LOCOPUS_LANGUAGE=%q\n' "$LOCOPUS_SHELL_LANGUAGE"
    printf 'rm -f -- "$0"\nrmdir -- "${0%%/*}" 2>/dev/null || :\n'
    if [ -n "${launch_mode:-}" ]; then
      printf 'exec %q session %q --locopus %q %q %q %q --\n' "$QWEN4_ROOT/bin/locopus" "$dir" "$launch_mode" "$QWEN4_MAX_CONTEXT" "$QWEN4_ENGINE" "$QWEN4_MODEL_PATH"
    else
      printf 'exec %q session %q --%s\n' "$QWEN4_ROOT/bin/locopus" "$dir" "$extra"
    fi
  } > "$f"
  if ! chmod 700 "$f" || ! open -a Terminal "$f"; then
    rm -f "$f"
    rmdir "$QWEN4_SESSIONS_DIR" 2>/dev/null || :
    qwen4_log 'open: could not open Terminal'
    return 1
  fi
  qwen4_recent_add "$dir"
  qwen4_log "$(printf 'open: requested a Terminal window for %s' "$dir")"
}

qwen4_session() {
  local dir="$1" rc ans ctx
  shift
  [[ "$dir" != *$'\n'* ]] || { locopus_printf 'The folder name contains a newline. Rename it and try again.\n' >&2; return 1; }
  [ -d "$dir" ] || { locopus_printf '❌ Folder not found: %s\n' "$dir"; return 1; }
  cd "$dir" || return 1
  qwen4_client_register
  printf '\033]0;Locopus · %s\007' "$(basename "$dir")"
  locopus_printf '\n  🟣 Locopus — Claude Code with a local model\n'
  locopus_printf '     Folder: %s\n\n' "$dir"

  while :; do
    qwen4_server_start; rc=$?
    if [ $rc -ne 0 ]; then
      locopus_printf '\n❌ Could not start %s. See the details above.\n' "$(qwen4_family_name)"
    else
      if [ "$(qwen4_server_state)" != ready ]; then
        locopus_printf '  The model is loading into memory. This can take a few minutes.\n'
        locopus_printf '  Claude Code opens automatically when it is ready.\n\n'
      fi
      qwen4_server_wait progress; rc=$?
      if [ $rc -eq 0 ]; then
        local permission_text vision_text context_text
        ctx="$(qwen4_session_context)"
        context_text="$ctx"
        [ "$ctx" != "$(qwen4_ctx_tokens)" ] || context_text="$QWEN4_MAX_CONTEXT"
        if [ -d "$QWEN4_MODEL_PATH" ]; then vision_text="MLX"
        elif [ -s "$QWEN4_PROJECTORFILE" ]; then vision_text="$(locopus_text 'projector connected')"
        else vision_text="$(locopus_text off)"; fi
        case "$QWEN4_PERMISSION_MODE" in
          inherit) permission_text="$(locopus_text 'Claude Code settings')" ;;
          plan) permission_text="$(locopus_text 'planning only')" ;;
          acceptEdits) permission_text="$(locopus_text 'edit without prompts')" ;;
          auto) permission_text="$(locopus_text auto)" ;;
          bypassPermissions) permission_text="$(locopus_text 'full access')" ;;
          *) permission_text="$(locopus_text 'ask first')" ;;
        esac
        locopus_printf '  Engine: %s · context: %s · permissions: %s · vision: %s\n' \
          "$(qwen4_engine_name "$(qwen4_running_engine)")" "$context_text" "$permission_text" "$vision_text"
        locopus_printf '  ✅ %s is ready. Opening Claude Code…\n\n' "$(qwen4_family_name)"
        qwen4_log "$(printf 'session: opening Claude Code in %s' "$dir")"
        qwen4_run_claude "$ctx" "$@"; rc=$?
        [ "$rc" != 0 ] || return 0
        locopus_printf '\n  Claude Code exited.\n'
      else
        locopus_printf '\n❌ %s could not start.\n' "$(qwen4_family_name)"
      fi
    fi
    # A waiting prompt can release the model until a client needs it again.
    qwen4_client_unregister
    locopus_printf '\n  Press R and Return to start again, or Return to close this window:\040'
    read -r ans || break
    case "$ans" in r|R|$'\xd0\xba'|$'\xd0\x9a') printf '\n'; qwen4_client_register; continue ;; *) break ;; esac
  done
  return 0
}
