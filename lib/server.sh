# shellcheck shell=bash

QWEN4_EXITFILE="$QWEN4_HOME/splash.exit"  # Exit status and timestamp.
QWEN4_STARTFILE="$QWEN4_HOME/splash.started"
QWEN4_SPLASH_HOME="$QWEN4_HOME/splash-home"  # Isolated HOME for the engine.
QWEN4_ENGINEFILE="$QWEN4_HOME/server.engine"
QWEN4_PROJECTORFILE="$QWEN4_HOME/server.projector"
QWEN4_WRAPPERFILE="$QWEN4_HOME/splash.wrapper"

QWEN4_E_NODISK=2; QWEN4_E_NOMODEL=3; QWEN4_E_UNSET=4; QWEN4_E_PARTS=5
QWEN4_E_PORT=10; QWEN4_E_NOSPLASH=11; QWEN4_E_NODRAFT=12; QWEN4_E_FAILED=13; QWEN4_E_TIMEOUT=14
QWEN4_E_NOCLAUDE=15; QWEN4_E_BUSY=16; QWEN4_E_NOLLAMA=17; QWEN4_E_NOMTP=18; QWEN4_E_SPLASH_HARDWARE=19

QWEN4_E_NOOMLX=20; QWEN4_E_TOKENIZER=21
. "$QWEN4_ROOT/lib/mtp.sh"
. "$QWEN4_ROOT/lib/omlx.sh"
qwen4_is_llama() { case "$1" in llama|mtp) return 0 ;; *) return 1 ;; esac; }
# Store only a Homebrew version, never a command or arbitrary path.
qwen4_keg_bin() {
  local exe="$1" version="$2" pkg="$1" brew root path
  [[ "$version" =~ ^[a-zA-Z0-9][a-zA-Z0-9._+-]*$ ]] || return 1
  [ "$exe" != llama-server ] || pkg=llama.cpp
  brew="$(command -v brew)" || return 1
  root="${brew%/bin/brew}/Cellar/$pkg/$version"
  path="$root/bin/$exe"
  [ -x "$path" ] && [ ! -L "$root" ] && [ ! -L "$path" ] || return 1
  printf '%s' "$path"
}
qwen4_engine_bin() {
  local file="$QWEN4_HOME/$1.pin"
  if [ -f "$file" ]; then
    qwen4_keg_bin "$1" "$(cat "$file")" && return 0
  fi
  command -v "$1" 2>/dev/null
}
qwen4_splash_bin() { qwen4_engine_bin splash; }
qwen4_llama_bin() { qwen4_engine_bin llama-server; }

qwen4_engine_name() {
  case "${1:-$QWEN4_ENGINE}" in
    omlx) printf 'oMLX' ;;
    llama) printf 'llama.cpp' ;;
    mtp) locopus_printf 'llama.cpp + MTP head' ;;
    *)   printf 'Splash + DFlash2' ;;
  esac
}

qwen4_running_engine() {
  local e; e="$(cat "$QWEN4_ENGINEFILE" 2>/dev/null)"
  printf '%s' "${e:-$QWEN4_ENGINE}"
}

qwen4_ready_path() { qwen4_is_llama "$(qwen4_running_engine)" && printf '/health' || printf '/ready'; }

qwen4_duration_seconds() {
  case "$1" in
    ''|off|OFF) return 0 ;;
    *[0-9]h) printf '%s' $(( ${1%h} * 3600 )) ;;
    *[0-9]m) printf '%s' $(( ${1%m} * 60 )) ;;
    *[0-9]s) printf '%s' "${1%s}" ;;
    *[!0-9]*) return 0 ;;
    *) printf '%s' "$1" ;;
  esac
}

qwen4_mtp_path() {
  [ ! -d "$QWEN4_MODEL_PATH" ] || return 0
  [ -n "$QWEN4_MODEL_PATH" ] || return 0
  local f dir
  dir="$(dirname "$QWEN4_MODEL_PATH")"
  for f in "$QWEN4_MTP_PATH" "$dir"/[Mm][Tt][Pp]-*.gguf "$dir"/*-[Mm][Tt][Pp]-*.gguf "$dir"/*-[Mm][Tt][Pp].gguf; do
    [ -f "$f" ] && [ ! "$f" -ef "$QWEN4_MODEL_PATH" ] && [ "$(head -c 4 "$f")" = GGUF ] || continue
    case "${f##*/}" in *-00001-of-?????.gguf) ;; *-?????-of-?????.gguf) continue ;; esac
    [ -z "$(qwen4_missing_parts "$f")" ] || continue
    printf '%s' "$f"
    return 0
  done
  return 0
}

qwen4_url() { printf 'http://%s:%s%s' "$QWEN4_HOST" "$QWEN4_PORT" "$1"; }

qwen4_engine_json() {
  curl -fsS --noproxy '*' --max-time 2 --max-filesize 1048576 \
    -H @<(printf 'Authorization: Bearer %s\n' "$QWEN4_API_KEY") "$(qwen4_url "$1")" 2>/dev/null
}

# Read the running engine's limit, which may be lower than the launch request.
qwen4_effective_context() {
  local engine path
  engine="$(qwen4_running_engine)"
  if qwen4_is_llama "$engine"; then path=/props; else path=/v1/models; fi
  qwen4_engine_json "$path" |
    /usr/bin/perl -MJSON::PP -0777 -e '
      my $value = eval {
        my $body = decode_json(scalar <STDIN>);
        if ($ARGV[0] eq "/props") {
          $body->{default_generation_settings}->{n_ctx};
        } else {
          my ($model) = grep { $_->{id} eq $ARGV[1] } @{$body->{data}};
          $model->{context_length} // $model->{max_model_len};
        }
      };
      print $value if defined($value) && $value =~ /^[1-9][0-9]{0,8}$/;
    ' -- "$path" "$(qwen4_model_id "$(qwen4_served_model)")"
}

qwen4_session_context() {
  local requested actual
  requested="$(cat "$QWEN4_HOME/server.context" 2>/dev/null)"
  requested="$(qwen4_ctx_tokens "$requested")" || requested="$(qwen4_ctx_tokens)"
  actual="$(qwen4_effective_context)"
  if [ -n "$actual" ] && [ "$actual" -lt "$requested" ]; then
    printf '%s' "$actual"
  else
    printf '%s' "$requested"
  fi
}

qwen4_http_code() {
  curl -s -o /dev/null -w '%{http_code}' --noproxy '*' --max-time "${2:-3}" "$(qwen4_url "$1")" 2>/dev/null || true
}

qwen4_wrapper_matches() {
  ps -ww -p "$1" -o command= 2>/dev/null |
    grep -qF "/bin/bash $QWEN4_ROOT/lib/serve-wrapper.sh $QWEN4_PIDFILE $QWEN4_EXITFILE "
}

qwen4_server_pid() {
  local pid parent
  [ -f "$QWEN4_PIDFILE" ] || return 0
  pid="$(cat "$QWEN4_PIDFILE" 2>/dev/null)"
  [[ "$pid" =~ ^[1-9][0-9]*$ ]] || return 0
  parent="$(ps -p "$pid" -o ppid= | tr -d ' ')"
  [[ "$parent" =~ ^[1-9][0-9]*$ ]] || return 0
  # The PID file can refer to the wrapper itself while the engine is starting.
  if qwen4_wrapper_matches "$pid,$parent"; then
    printf '%s' "$pid"
  fi
}

# The caller may pass the port owner it already looked up.
qwen4_server_state() {
  local pid code wrapper
  pid="$(qwen4_server_pid)"
  if [ -n "$pid" ] && [ "$(qwen4_running_engine)" = omlx ]; then
    qwen4_omlx_state "$pid"
    return
  fi
  code="$(qwen4_http_code "$(qwen4_ready_path)")"
  if [ -n "$pid" ]; then
    case "$code" in
      200) echo ready ;;
      000) echo starting ;;
      503) qwen4_is_llama "$(qwen4_running_engine)" && echo starting || echo busy ;;
      *)   echo busy ;;
    esac
    return 0
  fi
  if [ -n "${1-$(qwen4_port_owner "$QWEN4_PORT")}" ] || [ "$code" != "000" ]; then
    # A start moves away from the oMLX app's own server (qwen4_server_start_locked).
    qwen4_port_omlx_app "$QWEN4_PORT" || { echo foreign; return 0; }
  fi
  if [ ! -s "$QWEN4_EXITFILE" ]; then
    # The wrapper may still be recording a crash after the engine PID disappears.
    wrapper="$(cat "$QWEN4_WRAPPERFILE" 2>/dev/null)"
    if [[ "$wrapper" =~ ^[1-9][0-9]*$ ]] && qwen4_wrapper_matches "$wrapper"; then
      echo busy; return 0
    fi
  fi
  if [ -s "$QWEN4_EXITFILE" ]; then
    local rc; rc="$(awk '{print $1}' "$QWEN4_EXITFILE" 2>/dev/null)"
    if [ -n "$rc" ] && [ "$rc" != "0" ]; then
      echo failed; return 0
    fi
  fi
  echo stopped
}

qwen4_server_log_tail() {
  local n="${1:-15}"
  [ -f "$QWEN4_SERVER_LOG" ] || return 0
  # Take a bounded tail and exclude previous launches from failure diagnostics.
  { [ ! -f "$QWEN4_SERVER_LOG.1" ] || tail -n 3000 "$QWEN4_SERVER_LOG.1"; tail -n 3000 "$QWEN4_SERVER_LOG"; } \
    | awk -v start="$QWEN4_SERVER_LOG_START" -v legacy="$QWEN4_SERVER_LOG_LEGACY" \
      'index($0, start) == 1 || index($0, legacy) == 1 {k=0} {a[++k]=$0} END {for (i=1; i<=k; i++) print a[i]}' \
    | grep -v '^[[:space:]]*$' | tail -n "$n"
}

qwen4_explain_failure() {
  local tail; tail="$(qwen4_server_log_tail 60)"
  if printf '%s' "$tail" | grep -qiE 'out of memory|not enough memory|insufficient memory|memory budget|cannot allocate|MTLBuffer|wired|failed to allocate|unable to allocate'; then
    locopus_printf 'The model ran out of memory. Close other memory-intensive apps and retry.'
  elif printf '%s' "$tail" | grep -qiE 'already serving'; then
    locopus_printf 'Another Splash server is using port %s. Stop it or change the port in Updates and logs.' "$QWEN4_PORT"
  elif printf '%s' "$tail" | grep -qiE 'address already in use|Errno 48|couldn.t bind'; then
    locopus_printf 'Port %s is in use by another program.' "$QWEN4_PORT"
  elif printf '%s' "$tail" | grep -qiE 'tokenizer-compat|only a tiktoken tokenizer'; then
    locopus_text 'Splash needs the compatible Qwen4 tokenizer. Open Model and engine and run Set Up Splash.'
  elif printf '%s' "$tail" | grep -qiE 'unsupported GGUF|cannot prepare|not a .*model|family|failed to load model|unknown model architecture'; then
    locopus_printf 'Could not open the model. The file may be damaged or unsupported by the selected engine. Choose another model in Model and engine.'
  elif printf '%s' "$tail" | grep -qiE 'No such file|not found|cannot resolve|FileNotFound'; then
    locopus_printf 'The server could not find the model or draft file. Check whether the drive disconnected during startup.'
  elif printf '%s' "$tail" | grep -qiE 'Input/output error|Errno 5|I/O error'; then
    locopus_printf 'Disk read error. Check that the model drive is still connected.'
  else
    locopus_printf 'The model server (%s) exited unexpectedly.' "$(qwen4_engine_name "$(qwen4_running_engine)")"
  fi
}

qwen4_failure_report() {
  locopus_printf '%s\n\nRecent log lines (%s):\n%s\n' "$(qwen4_explain_failure)" "$QWEN4_SERVER_LOG" "$(qwen4_server_log_tail 12)"
}

# Serialize server lifecycle changes across concurrent CLI and GUI requests.
qwen4_lock() {
  local i=0 holder
  mkdir -p "$QWEN4_HOME"
  while ! mkdir "$QWEN4_LOCKDIR" 2>/dev/null; do
    holder="$(cat "$QWEN4_LOCKDIR/pid" 2>/dev/null)"
    [ "$holder" = "$$" ] && return 0  # Nested callers may already hold the start lock.
    i=$((i + 1))
    # Recover a stale lock or one left without a recorded owner.
    if { [[ "$holder" =~ ^[1-9][0-9]+$ ]] && ! kill -0 "$holder" 2>/dev/null; } ||
       { [ -z "$holder" ] && [ "$i" -gt 25 ]; }; then
      if [ "$(cat "$QWEN4_LOCKDIR/pid" 2>/dev/null)" = "$holder" ]; then
        [ -z "$holder" ] || rm -f "$QWEN4_LOCKDIR/pid"
        rmdir "$QWEN4_LOCKDIR" 2>/dev/null
      fi
      continue
    fi
    if [ "$i" -gt 300 ]; then  # Allow about one minute for other lifecycle operations.
      locopus_printf 'The model is starting or stopping. Wait a moment and try again.\n' >&2
      return $QWEN4_E_BUSY
    fi
    sleep 0.2
  done
  printf '%s\n' "$$" > "$QWEN4_LOCKDIR/pid" || { rmdir "$QWEN4_LOCKDIR" 2>/dev/null; return 1; }
}
qwen4_unlock() {
  if [ "$(cat "$QWEN4_LOCKDIR/pid" 2>/dev/null)" = "$$" ]; then
    rm -f "$QWEN4_LOCKDIR/pid" && rmdir "$QWEN4_LOCKDIR"
  fi
}

qwen4_start_lock_traps() {
  trap 'qwen4_unlock' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  trap 'exit 129' HUP
}

qwen4_clear_server_runtime() {
  rm -f "$QWEN4_ENGINEFILE" "$QWEN4_PROJECTORFILE" "$QWEN4_WRAPPERFILE" "$QWEN4_HOME/server.model" \
    "$QWEN4_HOME/server.context" "$QWEN4_HOME/server.speculation" "$QWEN4_HOME/server.omlx-log"
  rmdir "$QWEN4_HOME/tmp" 2>/dev/null || true
}

qwen4_preflight() {
  local rc missing
  if [ "$QWEN4_ENGINE" = omlx ]; then
    [ -d "$QWEN4_MODEL_PATH" ] || { echo "$(locopus_text 'Choose an MLX folder for oMLX.')" >&2; return $QWEN4_E_NOMODEL; }
    qwen4_omlx_bin >/dev/null || { echo "$(locopus_text 'oMLX is not installed. Choose it under Model and engine, and Locopus will install it.')" >&2; return $QWEN4_E_NOOMLX; }
    if qwen4_omlx_needs_code && ! qwen4_omlx_trusted; then
      echo "$(locopus_text 'This model needs Python code. Allow it in Model and engine only if you trust the source.')" >&2
      return $QWEN4_E_FAILED
    fi
  elif qwen4_is_llama "$QWEN4_ENGINE"; then
    [ -f "$QWEN4_MODEL_PATH" ] || { echo "$(locopus_text 'llama.cpp requires a GGUF file.')" >&2; return $QWEN4_E_NOMODEL; }
    [ -n "$(qwen4_llama_bin)" ] || {
      locopus_printf 'llama.cpp is missing. Open setup from Model and engine.\n' >&2
      return $QWEN4_E_NOLLAMA; }
  else
    qwen4_splash_supported || {
      locopus_printf 'Splash requires Apple M3 or later. Choose oMLX for MLX or llama.cpp for GGUF.\n' >&2
      return $QWEN4_E_SPLASH_HARDWARE; }
    [ -n "$(qwen4_splash_bin)" ] || {
      locopus_printf 'Splash is missing. Open Locopus setup.\n' >&2
      return $QWEN4_E_NOSPLASH; }
  fi
  qwen4_check_model; rc=$?
  case $rc in
    0) ;;
    2) printf '%s\n' "$(qwen4_model_problem_text 2)" >&2; return $QWEN4_E_NODISK ;;
    3) printf '%s\n' "$(qwen4_model_problem_text 3)" >&2; return $QWEN4_E_NOMODEL ;;
    *) printf '%s\n' "$(qwen4_model_problem_text 4)" >&2; return $QWEN4_E_UNSET ;;
  esac
  missing="$(qwen4_missing_parts "$QWEN4_MODEL_PATH")"
  if [ -n "$missing" ]; then
    locopus_printf 'Model shards are missing:\n%s\nPut all shards in the same folder.\n' "$missing" >&2
    return $QWEN4_E_PARTS
  fi
  if [ "$QWEN4_ENGINE" = splash ] && ! qwen4_splash_fits; then
    echo "$(locopus_text "$QWEN4_NO_SPLASH_TEXT")" >&2
    return $QWEN4_E_NODRAFT
  elif [ "$QWEN4_ENGINE" = mtp ]; then
    qwen4_can_mtp || {
      locopus_printf 'No embedded or external MTP head was found. Choose plain llama.cpp or Splash.\n' >&2
      return $QWEN4_E_NOMTP; }
  elif [ "$QWEN4_ENGINE" = splash ] && qwen4_family_draft; then
    [ -z "$QWEN4_FD_SPLASH_MIN" ] || qwen4_splash_at_least "$QWEN4_FD_SPLASH_MIN" || {
      locopus_printf '%s in Splash needs Splash %s or later. Update Splash in Updates and logs.\n' \
        "$(qwen4_family_name "$QWEN4_MODEL_PATH")" "$QWEN4_FD_SPLASH_MIN" >&2
      return $QWEN4_E_NOSPLASH; }
    qwen4_family_draft_ok "$(qwen4_family_draft_dir)" || {
      locopus_printf 'Splash requires the %s draft model.\nLocopus setup can download it (about %s GB).\n' \
        "$(qwen4_family_name "$QWEN4_MODEL_PATH")" "$(qwen4_family_draft_gb)" >&2
      return $QWEN4_E_NODRAFT; }
  elif [ "$QWEN4_ENGINE" = splash ]; then
    qwen4_draft_ok "$QWEN4_DRAFT_DIR" || {
      locopus_printf 'Splash requires the DFlash2 draft model.\nLocopus setup can download it (about 790 MB).\n' >&2
      return $QWEN4_E_NODRAFT; }
    if qwen4_needs_tokenizer && ! qwen4_tokenizer_ok; then
      echo "$(locopus_text 'Splash needs the compatible Qwen4 tokenizer. Open Model and engine and run Set Up Splash.')" >&2
      return $QWEN4_E_TOKENIZER
    fi
  fi
  return 0
}

# Split extra flags on whitespace with globbing disabled. Keep loopback and authentication settings fixed.
qwen4_safe_extra_args() {
  [ -n "$1" ] || return 0
  local a skip=0
  set -f
  # shellcheck disable=SC2086
  for a in $1; do
    if [ $skip = 1 ]; then skip=0; continue; fi
    case "$a" in
      --host|--allowed-host|--allowed-origin|--api-key|--api-key-file|--port|--path|--connect|--ui-mcp-proxy-allow-private-urls) skip=1; qwen4_log "$(printf 'ignoring unsafe flag from settings: %s' "$a")" ;;
      --ui-mcp-proxy|--webui-mcp-proxy) qwen4_log "$(printf 'ignoring unsafe flag from settings: %s' "$a")" ;;
      --host=*|--allowed-host=*|--allowed-origin=*|--api-key=*|--api-key-file=*|--port=*|--path=*|--connect=*) qwen4_log "$(printf 'ignoring unsafe flag from settings: %s' "${a%%=*}")" ;;
      *) printf '%s\n' "$a" ;;
    esac
  done
  set +f
}

# llama.cpp stops at a projector type it does not know. Its library lists the types it reads.
qwen4_llama_reads() {
  local bin; bin="$(qwen4_llama_bin)"
  [ -n "$bin" ] && bin="$(/usr/bin/perl -MCwd=abs_path -e 'print abs_path(shift) // ""' "$bin")" &&
    LC_ALL=C grep -aqE "(^|[^a-z0-9.-])${1//./\\.}([^a-z0-9.-]|\$)" "${bin%/*}"/../lib/libmtmd.dylib "$bin" 2>/dev/null
}

# Homebrew still ships a llama.cpp without the picture format of Muse Glimmer 1.5.
qwen4_projector_unread() {
  qwen4_is_llama "$QWEN4_ENGINE" && [ "$(qwen4_model_family)" = muse ] && ! qwen4_llama_reads muse-glimmer-1.5
}

qwen4_projector_ok() {
  local file="$1" name type
  [ -f "$file" ] && [ ! "$file" -ef "$QWEN4_MODEL_PATH" ] || return 1
  case "$file" in *\"*|*$'\n'*|*$'\r'*) return 1 ;; esac
  name="$(printf '%s' "${file##*/}" | tr '[:upper:]' '[:lower:]')"
  case "$name" in mmproj*.gguf|*-mmproj*.gguf) ;; *) return 1 ;; esac
  [ "$(head -c 4 "$file")" = GGUF ] || return 1
  # A projector of another model family stops either engine from starting.
  type="$(qwen4_gguf_string "$file" clip.vision.projector_type)" ||
    type="$(qwen4_gguf_string "$file" clip.projector_type)" || type=""
  qwen4_family_compute
  case "$QWEN4_FAMILY_VALUE" in
    # Splash reads the two-frame muse-glimmer-1.5 projector. llama.cpp learned it after 1.2.0.
    muse) case "$type" in muse-glimmer|muse-glimmer-1.5) ;; *) return 1 ;; esac
      if qwen4_is_llama "$QWEN4_ENGINE"; then qwen4_llama_reads "$type"; else [ "$type" = muse-glimmer-1.5 ]; fi; return ;;
    inkling) [ "$type" = inkling2v ]; return ;;
  esac
  case "$type" in muse*|inkling*) return 1 ;; esac
  if ! qwen4_is_llama "$QWEN4_ENGINE"; then
    case "$name" in *f16*.gguf) ;; *) return 1 ;; esac
  fi
}

qwen4_projector_path() {
  local file dir
  [ -f "$QWEN4_MODEL_PATH" ] || return 0
  if qwen4_projector_ok "$QWEN4_MMPROJ_PATH"; then
    printf '%s' "$QWEN4_MMPROJ_PATH"
    return
  fi
  dir="${QWEN4_MODEL_PATH%/*}"
  for file in "$dir"/[Mm][Mm][Pp][Rr][Oo][Jj]*.[Gg][Gg][Uu][Ff] "$dir"/*-[Mm][Mm][Pp][Rr][Oo][Jj]*.[Gg][Gg][Uu][Ff]; do
    qwen4_projector_ok "$file" || continue
    printf '%s' "$file"
    return
  done
}

qwen4_projector_changed() {
  [ -f "$QWEN4_PROJECTORFILE" ] && [ "$(cat "$QWEN4_PROJECTORFILE")" != "$1" ]
}

# Emit one argument per line so model paths can contain spaces.
qwen4_serve_args() {
  local projector="${1-$(qwen4_projector_path)}"
  printf '%s\n' serve --model "$(qwen4_model_id)" --model-dir "$QWEN4_MODEL_PATH" \
    --draft-model "$(qwen4_active_draft_dir)" --offline \
    --host "$QWEN4_HOST" --port "$QWEN4_PORT" \
    --max-context "$(qwen4_ctx_tokens)" --max-concurrent-requests "$QWEN4_MAX_CONCURRENT" \
    --idle-release "$QWEN4_IDLE_RELEASE"
  # Splash can use vision weights from an MLX directory or a separate GGUF projector.
  if [ ! -d "$QWEN4_MODEL_PATH" ]; then
    if [ -n "$projector" ]; then
      printf '%s\n' --mmproj "$projector"
    else
      printf '%s\n' --language-only
    fi
  fi
  if [ -n "$QWEN4_MEMORY_LIMIT_GB" ]; then
    printf '%s\n' --max-memory "${QWEN4_MEMORY_LIMIT_GB}G"
  elif [ -n "$QWEN4_MAX_MEMORY" ]; then
    printf '%s\n' --max-memory "$QWEN4_MAX_MEMORY"
  fi
  [ -n "$QWEN4_MAX_CACHE_DISK" ] && printf '%s\n' --max-cache-disk "$QWEN4_MAX_CACHE_DISK"
  printf '%s\n' --no-webui
  qwen4_safe_extra_args "$QWEN4_SPLASH_EXTRA_ARGS"
}

# Pass the key through LLAMA_API_KEY to keep it out of the argument list.
qwen4_llama_args() {
  local projector="${1-$(qwen4_projector_path)}"
  printf '%s\n' -m "$QWEN4_MODEL_PATH"
  if [ "$QWEN4_ENGINE" = mtp ]; then
    printf '%s\n' --spec-type draft-mtp
    if ! qwen4_has_embedded_mtp "$QWEN4_MODEL_PATH"; then
      printf '%s\n' -md "$(qwen4_mtp_path)"
    fi
  fi
  printf '%s\n' \
    --alias "$(qwen4_model_id)" --host "$QWEN4_HOST" --port "$QWEN4_PORT" \
    -c "$(qwen4_ctx_tokens)" -np "$QWEN4_MAX_CONCURRENT" --kv-unified
  [ -z "$projector" ] || printf '%s\n' --mmproj "$projector"
  # Translate the model limit into the free GPU headroom expected by --fit-target.
  # The default 1 GB runs out on a 32 or 36 GB Mac while the model works.
  local ws_mib margin=1024 small=no
  [ "$(qwen4_ram_gb)" -ge 48 ] || { small=yes; margin=2048; }
  if [ -n "$QWEN4_MEMORY_LIMIT_GB" ]; then
    ws_mib=$(( $(sysctl -n hw.memsize) / 1048576 * 78 / 100 - QWEN4_MEMORY_LIMIT_GB * 1024 ))
    [ "$ws_mib" -le "$margin" ] || margin="$ws_mib"
  fi
  [ "$small$QWEN4_MEMORY_LIMIT_GB" = no ] || printf '%s\n' --fit-target "$margin"
  # Inkling 2 has no Flash Attention in llama.cpp, so its work buffer takes 12 GB at the default 512.
  if [ "$small" = yes ] && [ "$(qwen4_model_family)" = inkling ]; then printf '%s\n' --ubatch-size 64; fi
  local idle; idle="$(qwen4_duration_seconds "$QWEN4_IDLE_RELEASE")"
  [ -n "$idle" ] && printf '%s\n' --sleep-idle-seconds "$idle"
  # Keep mmap enabled so infrequently used experts can be read on demand.
  qwen4_safe_extra_args "$QWEN4_LLAMA_EXTRA_ARGS"
}

qwen4_server_start() {
  local own_lock=no rc=0
  qwen4_preflight || return $?
  if [ "$(cat "$QWEN4_LOCKDIR/pid" 2>/dev/null)" != "$$" ]; then
    qwen4_lock || return $?
    own_lock=yes
  fi
  qwen4_server_start_locked || rc=$?
  [ "$own_lock" = no ] || qwen4_unlock
  return "$rc"
}

qwen4_server_start_locked() {
  local state owner rc bin port
  state="$(qwen4_server_state)"
  if [ "$state" = failed ] && [ -n "$(qwen4_server_pid)" ]; then
    # Failed pinned-model preloads leave an empty oMLX server listening.
    if [ "$(qwen4_running_engine)" = omlx ] && [ "$(qwen4_windows_count)" = 0 ]; then
      qwen4_server_stop >/dev/null || return $QWEN4_E_FAILED
    else
      qwen4_failure_report >&2
      return $QWEN4_E_FAILED
    fi
  fi
  case "$state" in
    ready|starting) qwen4_log "$(printf 'start: server already running (%s)' "$state")"; return 0 ;;
    busy)
      if [ -n "$(qwen4_server_pid)" ]; then
        qwen4_log "$(printf 'start: server already running (%s)' "$state")"
        return 0
      fi ;;
    foreign)
      owner="$(qwen4_port_owner "$QWEN4_PORT")"
      locopus_printf 'Port %s is in use by another program%s.\nClose it or change the port in Updates and logs.\n' \
        "$QWEN4_PORT" "${owner:+: $owner}" >&2
      return $QWEN4_E_PORT ;;
  esac
  # Use a free port instead of failing on the oMLX app's own server. Sessions read the port
  # when they start.
  if qwen4_port_omlx_app "$QWEN4_PORT" && port="$(qwen4_free_port)"; then
    locopus_printf 'The oMLX app is using port %s. Locopus switched to port %s.\n' "$QWEN4_PORT" "$port"
    qwen4_log "$(printf 'port: %s is used by the oMLX app, switched to %s' "$QWEN4_PORT" "$port")"
    qwen4_set_config QWEN4_PORT "$port" || return $QWEN4_E_FAILED
    QWEN4_PORT="$port"
  fi

  [ -n "$QWEN4_API_KEY" ] || { QWEN4_API_KEY="$(openssl rand -hex 24)"; qwen4_set_config QWEN4_API_KEY "$QWEN4_API_KEY"; }

  if ! locopus_secure_logs; then
    qwen4_die "$(locopus_printf 'Could not protect the log directory: %s' "$QWEN4_LOG_DIR")"
  fi
  mkdir -p "$QWEN4_SPLASH_HOME" "$QWEN4_HOME/tmp"
  [ "$QWEN4_ENGINE" != splash ] || mkdir -p "$QWEN4_HOME/splash-data"
  if ! printf '\n%s%s ===\nEngine: %s\nModel: %s\nPort: %s\n' \
    "$QWEN4_SERVER_LOG_START" "$(date '+%Y-%m-%d %H:%M:%S')" "$(qwen4_engine_name)" "$QWEN4_MODEL_PATH" "$QWEN4_PORT" |
    locopus_write_log "$QWEN4_SERVER_LOG"; then
    qwen4_die "$(locopus_printf 'Could not write the server log: %s' "$QWEN4_SERVER_LOG")"
  fi

  rm -f "$QWEN4_EXITFILE" "$QWEN4_PIDFILE" "$QWEN4_HOME/stop.requested"
  date +%s > "$QWEN4_STARTFILE"
  printf '%s' "$QWEN4_MAX_CONTEXT" > "$QWEN4_HOME/server.context"
  printf '%s' "$QWEN4_MODEL_PATH" > "$QWEN4_HOME/server.model"
  printf '%s' "$QWEN4_ENGINE" > "$QWEN4_ENGINEFILE"

  # macOS Bash 3.2 has no mapfile.
  local args=() line projector
  projector="$(qwen4_projector_path)"
  if ! (umask 077; printf '%s' "$projector" > "$QWEN4_PROJECTORFILE"); then
    qwen4_clear_server_runtime
    qwen4_die "$(locopus_text 'Could not save the vision projector setting for this launch.')"
  fi
  local speculation="" spec_value expect_speculation=0 engine_env=() engine_home="$QWEN4_SPLASH_HOME"
  # oMLX keeps up to 5 GB of cache for each model. Keep it for the selected model only.
  local profile old
  profile="$QWEN4_HOME/omlx/$(printf '%s' "$QWEN4_MODEL_PATH" | /usr/bin/shasum -a 256 | cut -d' ' -f1)"
  for old in "$QWEN4_HOME"/omlx/*; do
    case "$old" in "$profile"|*/draft-*) ;; *) rm -rf "$old" ;; esac
  done
  if [ "$QWEN4_ENGINE" = omlx ]; then
    # Remember the log position, never the model path or engine output.
    /usr/bin/stat -f '%i %z' "$QWEN4_SERVER_LOG" > "$QWEN4_HOME/server.omlx-log" || :
    local mode draft="" guard
    bin="$(qwen4_omlx_bin)"
    mode="$(qwen4_omlx_mode)"
    if [ "$mode" = dflash2 ] && ! draft="$(qwen4_omlx_draft)"; then
      qwen4_clear_server_runtime
      qwen4_die "$(locopus_text 'Could not prepare DFlash2 for oMLX. It needs 2 GB of free space on this Mac.')"
    fi
    if ! qwen4_omlx_prepare "$profile" "$mode" "$draft"; then
      qwen4_clear_server_runtime
      qwen4_die "$(locopus_text 'Could not prepare the oMLX profile.')"
    fi
    engine_home="$profile"
    engine_env=(OMLX_API_KEY="$QWEN4_API_KEY" OMLX_BASE_PATH="$profile")
    args=(serve --headless --base-path "$profile" --model-dir "$profile/models"
      --host "$QWEN4_HOST" --port "$QWEN4_PORT" --no-hf-cache
      --max-concurrent-requests "$QWEN4_OMLX_CONCURRENT" --paged-ssd-cache-max-size 5GB)
    # CLI flags persist in the isolated oMLX profile. Explicitly clear a prior custom tier.
    guard="$(qwen4_omlx_guard)"
    if [ -n "$guard" ]; then args+=(--memory-guard-gb "$guard")
    else args+=(--memory-guard balanced); fi
    speculation="$(qwen4_omlx_speculation)"
  elif qwen4_is_llama "$QWEN4_ENGINE"; then
    bin="$(qwen4_llama_bin)"
    while IFS= read -r line; do args+=("$line"); done < <(qwen4_llama_args "$projector")
  else
    bin="$(qwen4_splash_bin)"
    while IFS= read -r line; do args+=("$line"); done < <(qwen4_serve_args "$projector")
  fi

  # Aggregate draft counts only identify MTP when it is the sole requested mode.
  if qwen4_is_llama "$QWEN4_ENGINE"; then
    for line in "${args[@]}"; do
      if [ "$expect_speculation" = 1 ]; then
        spec_value="$line"
        expect_speculation=0
      else
        case "$line" in
          --spec-type) expect_speculation=1; continue ;;
          --spec-type=*) spec_value="${line#*=}" ;;
          *) continue ;;
        esac
      fi
      speculation="${speculation}${speculation:+,}$spec_value"
    done
  fi
  printf '%s' "${speculation:-none}" > "$QWEN4_HOME/server.speculation"
  # The copy of Muse's draft for oMLX takes 1.9 GB and is made again in seconds.
  [ "${speculation%%,*}" = dflash2 ] || rm -rf "$QWEN4_HOME"/omlx/draft-*

  # Detach the engine from the original Terminal and keep engine state under the Locopus data directory.
  # Remove inherited Claude and engine environment overrides before launch.
  local envclean=() v wrapper_pid
  for v in $(compgen -e | grep -E '^(ANTHROPIC|CLAUDE|LLAMA_ARG_|SPLASH_|OMLX_|PYTHONPATH|PYTHONHOME)'); do envclean+=(-u "$v"); done
  env ${envclean[@]+"${envclean[@]}"} \
  ${engine_env[@]+"${engine_env[@]}"} HOME="$engine_home" SPLASH_DATA_DIR="$QWEN4_HOME/splash-data" HF_HOME="$QWEN4_HOME/hf" \
  HF_HUB_CACHE="$QWEN4_HOME/hf/hub" HF_HUB_OFFLINE=1 LLAMA_CACHE="$QWEN4_HOME/llama-cache" TMPDIR="$QWEN4_HOME/tmp" \
  SPLASH_API_KEY="$QWEN4_API_KEY" LLAMA_API_KEY="$QWEN4_API_KEY" LOCOPUS_SERVER_LOG="$QWEN4_SERVER_LOG" \
  LOCOPUS_HIGH_PRIORITY="$QWEN4_HIGH_PRIORITY" \
    nohup /usr/bin/perl -MPOSIX -e '
      POSIX::setsid() >= 0 or die "setsid: $!";
      if ($ENV{OMLX_BASE_PATH}) { chdir $ENV{OMLX_BASE_PATH} or die "chdir: $!" }
      $SIG{INT} = "DEFAULT"; $SIG{TERM} = "DEFAULT";
      exec @ARGV or die "exec: $!"
    ' \
      /bin/bash "$QWEN4_ROOT/lib/serve-wrapper.sh" "$QWEN4_PIDFILE" "$QWEN4_EXITFILE" \
      "$bin" "${args[@]}" >/dev/null 2>&1 < /dev/null &
  wrapper_pid=$!
  (umask 077; printf '%s' "$wrapper_pid" > "$QWEN4_WRAPPERFILE")
  # Publish the wrapper PID until the child PID is recorded.
  [ -s "$QWEN4_PIDFILE" ] || echo "$wrapper_pid" > "$QWEN4_PIDFILE"
  disown 2>/dev/null || true

  # Wait up to five seconds for the engine PID.
  local i=0
  while [ $i -lt 50 ] && [ "$(cat "$QWEN4_PIDFILE" 2>/dev/null)" = "$wrapper_pid" ] && [ ! -f "$QWEN4_EXITFILE" ]; do sleep 0.1; i=$((i + 1)); done
  qwen4_log "$(printf 'start: engine %s (pid %s), model %s, port %s' "$(qwen4_engine_name)" "$(cat "$QWEN4_PIDFILE" 2>/dev/null)" "$QWEN4_MODEL_PATH" "$QWEN4_PORT")"
  if [ -f "$QWEN4_EXITFILE" ]; then
    rc="$(awk '{print $1}' "$QWEN4_EXITFILE")"
    [ "$rc" = "0" ] || { qwen4_failure_report >&2; return $QWEN4_E_FAILED; }
  fi
  case "$QWEN4_AUTOSTOP_MINUTES" in
    ''|0|*[!0-9]*) ;;
    *) nohup /usr/bin/perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV' /bin/bash "$QWEN4_ROOT/lib/autostop.sh" >/dev/null 2>&1 < /dev/null &
       disown 2>/dev/null || true ;;
  esac
  return 0
}

qwen4_server_phase() {
  local line
  if qwen4_is_llama "$(qwen4_running_engine)"; then
    line="$(qwen4_server_log_tail 40 | grep -E 'load_model|loading draft|llama_model_loader|warming up|server is listening|model loaded' | tail -1)"
    case "$line" in
      *loading\ draft*) locopus_printf 'Loading the MTP head' ;;
      *warming*) locopus_printf 'Warming up the model' ;;
      *load_model*|*listening*|*loaded*) locopus_printf 'Almost ready' ;;
      *) locopus_printf 'Loading the model' ;;
    esac
    return 0
  fi
  line="$(qwen4_server_log_tail 40 | grep -E 'Loading|Warming|Chat template|Preparing|Hashing|Checking|Weights|Ready' | tail -1)"
  line="$(printf '%s' "$line" | sed -E 's/^[0-9]{2}:[0-9]{2}:[0-9]{2} +//' | cut -c1-70)"
  case "$line" in
    *Warming*) locopus_printf 'Warming up the model: %s' "$(printf '%s' "$line" | grep -oE '[0-9]+ of [0-9]+' | sed "s/ of / $(locopus_text of) /")" ;;
    *Loading*|*Weights*) locopus_printf 'Loading model weights' ;;
    *Chat\ template*) locopus_printf 'Almost ready' ;;
    '') locopus_printf 'Checking model files' ;;
    *) printf '%s' "$line" ;;
  esac
}

qwen4_llama_broken() {
  qwen4_is_llama "$(qwen4_running_engine)" && qwen4_server_log_tail 200 | grep -q 'backend is in error state'
}

qwen4_server_wait() {
  local mode="${1:-}" start now elapsed state phase mrc i=0 warned="" name
  name="$(qwen4_family_name)"
  local spin=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)  # Use an array to preserve multibyte frames on Bash 3.2.
  start="$(cat "$QWEN4_STARTFILE" 2>/dev/null || qwen4_now)"
  while :; do
    state="$(qwen4_server_state)"
    # llama.cpp reports ready even when the GPU ran out of memory while loading, and then fails every request.
    if [ "$state" = ready ] && qwen4_llama_broken; then
      qwen4_log "start: llama.cpp ran out of GPU memory while loading"
      [ "$mode" = progress ] && printf '\r\033[K'
      qwen4_failure_report >&2
      qwen4_server_stop >/dev/null
      return $QWEN4_E_FAILED
    fi
    case "$state" in
      ready) [ "$mode" = progress ] && printf '\r\033[K'; return 0 ;;
      failed|stopped)
        [ "$mode" = progress ] && printf '\r\033[K'
        if [ "$state" = stopped ]; then
          locopus_printf '%s stopped while loading (by request or the idle timer).\n' "$name" >&2; return $QWEN4_E_FAILED
        fi
        qwen4_failure_report >&2; return $QWEN4_E_FAILED ;;
      foreign)
        [ "$mode" = progress ] && printf '\r\033[K'
        locopus_printf 'Port %s is in use by another program%s.\n' "$QWEN4_PORT" "$(o="$(qwen4_port_owner "$QWEN4_PORT")"; [ -n "$o" ] && printf ': %s' "$o")" >&2
        return $QWEN4_E_PORT ;;
    esac
    now="$(qwen4_now)"; elapsed=$((now - start))
    if [ "$elapsed" -gt "$QWEN4_START_TIMEOUT" ]; then
      [ "$mode" = progress ] && printf '\r\033[K'
      locopus_printf 'The model did not load within %s. See the log at %s.\n' "$(qwen4_fmt_duration "$QWEN4_START_TIMEOUT")" "$QWEN4_SERVER_LOG" >&2
      return $QWEN4_E_TIMEOUT
    fi
    if [ "$mode" = progress ]; then
      phase="$(qwen4_server_phase)"
      i=$(( (i + 1) % 10 ))
      locopus_printf '\r\033[K%s Loading %s… %s · %s' "${spin[$i]}" "$name" "$phase" "$(qwen4_fmt_duration "$elapsed")"
    fi
    if [ -z "$warned" ]; then
      mrc=0
      qwen4_check_model || mrc=$?
      if [ "$mrc" -ne 0 ]; then
        warned=1
        [ "$mode" = progress ] && printf '\r\033[K'
        printf '⚠️  %s\n' "$(qwen4_model_problem_text "$mrc" | head -1)" >&2
      fi
    fi
    sleep 1
  done
}

qwen4_stop_helpers() {
  local file="$QWEN4_HOME/autostop.pid" pid
  pid="$(cat "$file" 2>/dev/null)"
  case "$pid" in ''|*[!0-9]*) return 0 ;; esac
  [ "$pid" != "$$" ] || return 0
  if ps -p "$pid" -o command= 2>/dev/null | grep -qF "$QWEN4_ROOT/lib/autostop.sh"; then
    kill -TERM "$pid" 2>/dev/null
  fi
  rm -f "$file"
}

qwen4_clear_session_commands() {
  local command
  [ ! -L "$QWEN4_SESSIONS_DIR" ] && [ -d "$QWEN4_SESSIONS_DIR" ] || return 0
  for command in "$QWEN4_SESSIONS_DIR"/locopus-[0-9]*-[0-9]*-[0-9]*.command; do
    [ -f "$command" ] && [ ! -L "$command" ] && [ -O "$command" ] || continue
    rm -f "$command"
  done
  rmdir "$QWEN4_SESSIONS_DIR" 2>/dev/null || :
}

# Every process below the engine, as "pid start-time": the number alone can be reused.
qwen4_engine_children() {
  ps -axo pid=,ppid=,lstart= | awk -v root="$1" '
    { pid = $1; parent[pid] = $2; $1 = $2 = ""; sub(/^ +/, ""); started[pid] = $0 }
    END {
      for (pid in parent) {
        up = parent[pid]
        for (depth = 0; up > 1 && up != root && depth < 64; depth++) up = parent[up]
        if (up == root) print pid " " started[pid]
      }
    }'
}
qwen4_still_running() {
  [ -n "$1" ] || return 0
  ps -axo pid=,lstart= | awk '{ $1 = $1; print }' | grep -Fx -- "$1" | cut -d' ' -f1
}

qwen4_server_stop() {
  local pid i name
  pid="$(qwen4_server_pid)"; name="$(qwen4_family_name)"
  qwen4_stop_helpers
  if [ -z "$pid" ]; then
    qwen4_clear_session_commands
    [ "$(qwen4_server_state)" = foreign ] && { locopus_printf 'Port %s belongs to another server. It is still running.\n' "$QWEN4_PORT"; return 0; }
    locopus_printf 'The model is already stopped.\n'; return 0
  fi
  local children left; children="$(qwen4_engine_children "$pid")"
  # The wrapper treats an explicit stop as a successful exit.
  : > "$QWEN4_HOME/stop.requested"
  kill -TERM "$pid" 2>/dev/null
  i=0; while kill -0 "$pid" 2>/dev/null && [ $i -lt 100 ]; do sleep 0.2; i=$((i + 1)); done  # Allow twenty seconds for graceful shutdown.
  if kill -0 "$pid" 2>/dev/null; then
    kill -TERM "$pid" 2>/dev/null  # A second TERM asks Splash to stop immediately.
    i=0; while kill -0 "$pid" 2>/dev/null && [ $i -lt 50 ]; do sleep 0.2; i=$((i + 1)); done
  fi
  kill -0 "$pid" 2>/dev/null && kill -KILL "$pid" 2>/dev/null
  # Helpers normally leave with the engine. Close those that are still there after two seconds.
  i=0
  while left="$(qwen4_still_running "$children" | tr '\n' ' ')"; [ -n "$left" ] && [ $i -lt 20 ]; do
    if [ $i = 10 ]; then
      qwen4_log "stop: closing processes the engine left behind: $left"
      # shellcheck disable=SC2086
      kill -KILL $left 2>/dev/null
    fi
    sleep 0.2; i=$((i + 1))
  done
  if kill -0 "$pid" 2>/dev/null || [ -n "$left" ]; then
    qwen4_log "stop: processes survived SIGKILL; keeping the PID file: $pid $left"
    locopus_printf 'The model server did not exit. Check the model drive and retry in a minute.\n'
    return 1
  fi
  qwen4_clear_server_runtime
  rm -f "$QWEN4_PIDFILE"
  local d
  qwen4_clear_session_commands
  for d in hf llama-cache clients; do rmdir "$QWEN4_HOME/$d" 2>/dev/null; done
  qwen4_log "$(printf 'stop: server stopped (pid %s)' "$pid")"
  locopus_printf '%s stopped and released its memory.\n' "$name"
}

qwen4_server_clients() {
  lsof -nP -iTCP:"$QWEN4_PORT" -sTCP:ESTABLISHED 2>/dev/null | awk 'NR>1 && $1 !~ /python|splash|llama|omlx/' | wc -l | tr -d ' '
}
