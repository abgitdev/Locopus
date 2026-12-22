# shellcheck shell=bash
# Keep this file compatible with macOS Bash 3.2.

if [ -z "${QWEN4_ROOT:-}" ]; then
  QWEN4_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fi
. "$QWEN4_ROOT/lib/product.sh"
. "$QWEN4_ROOT/lib/language.sh"
# Source builds keep writable state in the checkout unless a caller supplies a data path.
QWEN4_HOME="${QWEN4_HOME:-$QWEN4_ROOT/runtime}"
QWEN4_CONFIG="$QWEN4_HOME/config.env"
if [ "${LOCOPUS_INSTALL:-0}" = 1 ]; then
  case "${LOCOPUS_SETUP_CONFIG:-}" in "$QWEN4_HOME"/tmp/install.*/config.env) QWEN4_CONFIG="$LOCOPUS_SETUP_CONFIG" ;; esac
fi
QWEN4_RECENT="$QWEN4_HOME/recent-projects.txt"
QWEN4_PIDFILE="$QWEN4_HOME/splash.pid"
QWEN4_LOCKDIR="$QWEN4_HOME/start.lock"
QWEN4_CLAUDE_CONFIG_DIR="$QWEN4_HOME/claude-config"
QWEN4_SESSIONS_DIR="$QWEN4_HOME/sessions"
QWEN4_LOG_DIR="${QWEN4_LOG_DIR:-$QWEN4_HOME/logs}"
[[ "$QWEN4_LOG_DIR" = /* ]] || QWEN4_LOG_DIR="$PWD/$QWEN4_LOG_DIR"
while [[ "$QWEN4_LOG_DIR" = */ && "$QWEN4_LOG_DIR" != / ]]; do QWEN4_LOG_DIR="${QWEN4_LOG_DIR%/}"; done
QWEN4_LAUNCHER_LOG="$QWEN4_LOG_DIR/launcher.log"
QWEN4_SERVER_LOG="$QWEN4_LOG_DIR/server.log"
QWEN4_SERVER_LOG_START="=== Locopus: server started "
# Keep existing logs readable after the launch marker changes.
QWEN4_SERVER_LOG_LEGACY=$'=== Locopus: \xd0\xb7\xd0\xb0\xd0\xbf\xd1\x83\xd1\x81\xd0\xba\x20\xd1\x81\xd0\xb5\xd1\x80\xd0\xb2\xd0\xb5\xd1\x80\xd0\xb0 '
QWEN4_INSTALL_LOG="$QWEN4_LOG_DIR/install.log"
QWEN4_CLAUDE_UPDATE_LOG="$QWEN4_LOG_DIR/update-claude.log"

# The server always binds to loopback.
QWEN4_HOST="127.0.0.1"

# LaunchServices may omit Homebrew and the user’s local bin directory from PATH.
export PATH="${QWEN4_TEST_PATH:-/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH}"

qwen4_mac_chip() {
  if [ -n "${QWEN4_TEST_CHIP:-}" ]; then printf '%s' "$QWEN4_TEST_CHIP"
  else sysctl -n machdep.cpu.brand_string 2>/dev/null; fi
}

qwen4_splash_supported() {
  local chip
  chip="${1-$(qwen4_mac_chip)}"
  [[ "$chip" =~ ^Apple[[:space:]]+M([0-9]+) ]] && [ "${BASH_REMATCH[1]}" -ge 3 ]
}

# Splash uses binary K and decimal M. The model’s native window is 2^20 tokens.
QWEN4_CONTEXT_MAX=1048576
qwen4_ctx_tokens() {
  local value="${1:-$QWEN4_MAX_CONTEXT}" number scale=1
  [[ "$value" =~ ^[1-9][0-9]{0,6}[KkMm]?$ ]] || return 1
  number="${value%[KkMm]}"
  case "$value" in *[Kk]) scale=1024 ;; *[Mm]) scale=1000000 ;; esac
  # Check before multiplying, including on hosts with 32-bit arithmetic.
  [ "$number" -le "$((QWEN4_CONTEXT_MAX / scale))" ] || return 1
  printf '%s' "$((number * scale))"
}

# Publish a same-volume temporary file or directory with an exclusive rename.
qwen4_rename() {
  /usr/bin/osascript -l JavaScript - "$1" "$2" "${3:-exclusive}" >/dev/null 2>&1 <<'JXA'
ObjC.bindFunction("renamex_np", ["int", ["char *", "char *", "unsigned int"]]);
function run(paths) {
    const RENAME_SWAP = 2, RENAME_EXCL = 4;
    const mode = paths[2] === "swap" ? RENAME_SWAP : RENAME_EXCL;
    if ($.renamex_np(paths[0], paths[1], mode) !== 0) throw Error("Rename failed");
}
JXA
}

# A store override retains the existing layout for custom installations.
qwen4_default_draft_dir() {
  if [ -n "${QWEN4_STORE:-}" ]; then printf '%s/Qwen4-35B-A3B-DFlash2' "$QWEN4_STORE"
  else printf '%s/Models/DFlash2' "$HOME"; fi
}

# Defaults overridden by config.env.
qwen4_defaults() {
  QWEN4_MODEL_PATH=""  # First GGUF shard or the MLX weights directory.
  QWEN4_DRAFT_DIR="$(qwen4_default_draft_dir)"
  QWEN4_MUSE_DRAFT_DIR=""  # Muse Glimmer's draft; blank looks beside the model.
  QWEN4_INKLING_DRAFT_DIR=""  # Inkling 2's draft; blank looks beside the model.
  QWEN4_FILE_RECORDS=""  # Size and SHA-256 records of installed auxiliary files.
  QWEN4_MODEL_ID="local/qwen4"  # Splash uses the owner/name format.
  QWEN4_PORT="8000"
  QWEN4_API_KEY=""
  QWEN4_MAX_CONTEXT="120K"  # 120K leaves room for two concurrent Splash requests on a 32 GB Mac.
  QWEN4_MAX_CONCURRENT="2"
  QWEN4_IDLE_RELEASE="30m"  # Time before Splash unloads idle weights. Use off to keep them loaded.
  QWEN4_AUTOSTOP_MINUTES="2"  # Minutes after the last window closes. Zero keeps the server running.
  QWEN4_MAX_MEMORY=""
  QWEN4_MEMORY_LIMIT_GB=""  # A blank memory limit delegates to the engine.
  QWEN4_INSTALLED_PROGRAMS=""  # Only dependencies installed by Locopus are eligible for removal.
  QWEN4_PERMISSION_MODE="inherit"
  QWEN4_MAX_CACHE_DISK=""
  QWEN4_ALLOW_WEBFETCH=""  # Zero blocks WebFetch. An empty value keeps the Claude Code default.
  QWEN4_ENGINE="splash"
  QWEN4_OMLX_MTP="auto"
  QWEN4_OMLX_CONCURRENT="1"  # Keep background calls out of the active decode batch.
  QWEN4_OMLX_TRUST=""
  QWEN4_MTP_PATH=""
  QWEN4_MMPROJ_PATH=""
  QWEN4_SPLASH_EXTRA_ARGS=""
  QWEN4_LLAMA_EXTRA_ARGS=""
  QWEN4_START_TIMEOUT="3600"
  QWEN4_HIGH_PRIORITY=""  # 1 asks macOS to schedule the engine as a foreground app.
}

QWEN4_CONFIG_KEYS="QWEN4_MODEL_PATH QWEN4_DRAFT_DIR QWEN4_MUSE_DRAFT_DIR QWEN4_INKLING_DRAFT_DIR QWEN4_HIGH_PRIORITY QWEN4_MODEL_ID QWEN4_PORT QWEN4_API_KEY QWEN4_MAX_CONTEXT \
QWEN4_MAX_CONCURRENT QWEN4_IDLE_RELEASE QWEN4_MAX_MEMORY QWEN4_MAX_CACHE_DISK QWEN4_ALLOW_WEBFETCH \
QWEN4_SPLASH_EXTRA_ARGS QWEN4_START_TIMEOUT QWEN4_ENGINE QWEN4_OMLX_MTP QWEN4_OMLX_CONCURRENT QWEN4_OMLX_TRUST QWEN4_MTP_PATH QWEN4_LLAMA_EXTRA_ARGS QWEN4_AUTOSTOP_MINUTES QWEN4_MMPROJ_PATH QWEN4_MEMORY_LIMIT_GB QWEN4_PERMISSION_MODE QWEN4_INSTALLED_PROGRAMS QWEN4_FILE_RECORDS"

# The oMLX runtime accepts a single fixed draft depth or an adaptive/disabled mode.
qwen4_valid_omlx_mtp() {
  case "${1:-}" in auto|[1-8]|off) return 0 ;; *) return 1 ;; esac
}

# Parse KEY="value" as data, keeping shell syntax inert.
qwen4_load_config() {
  qwen4_defaults
  [ -f "$QWEN4_CONFIG" ] || return 0
  local line key val shared="$QWEN4_DRAFT_DIR"
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in ''|'#'*) continue ;; esac
    key="${line%%=*}"
    val="${line#*=}"
    case " $QWEN4_CONFIG_KEYS " in
      *" $key "*) ;;
      *) continue ;;
    esac
    case "$val" in \"*\") val="${val#\"}"; val="${val%\"}" ;; esac
    printf -v "$key" '%s' "$val"
  done < "$QWEN4_CONFIG"
  case "$QWEN4_PORT" in ''|*[!0-9]*) QWEN4_PORT="8000" ;; esac
  case "$QWEN4_START_TIMEOUT" in ''|*[!0-9]*) QWEN4_START_TIMEOUT="3600" ;; esac
  qwen4_valid_omlx_mtp "$QWEN4_OMLX_MTP" || QWEN4_OMLX_MTP=auto
  [[ "$QWEN4_OMLX_CONCURRENT" =~ ^[1-8]$ ]] || QWEN4_OMLX_CONCURRENT="1"
  [ "$QWEN4_HIGH_PRIORITY" = 1 ] || QWEN4_HIGH_PRIORITY=""
  case "$QWEN4_ENGINE" in splash|omlx|llama|mtp) ;; *) QWEN4_ENGINE="splash" ;; esac
  # Validate values before using them in arithmetic or as engine options.
  qwen4_ctx_tokens >/dev/null || QWEN4_MAX_CONTEXT="120K"
  [[ "$QWEN4_MAX_CONCURRENT" =~ ^[1-8]$ ]] || QWEN4_MAX_CONCURRENT="2"
  [[ "$QWEN4_AUTOSTOP_MINUTES" =~ ^[0-9]+$ ]] || QWEN4_AUTOSTOP_MINUTES="2"
  [[ "$QWEN4_IDLE_RELEASE" =~ ^(off|[0-9]+[smh]?)$ ]] || QWEN4_IDLE_RELEASE="30m"
  [[ "$QWEN4_MAX_MEMORY" =~ ^([0-9]+[KkMmGg]?)?$ ]] || QWEN4_MAX_MEMORY=""
  [[ "$QWEN4_MEMORY_LIMIT_GB" =~ ^([1-9][0-9]{0,2})?$ ]] || QWEN4_MEMORY_LIMIT_GB=""
  case "$QWEN4_PERMISSION_MODE" in inherit|default|acceptEdits|plan|auto|bypassPermissions) ;; *) QWEN4_PERMISSION_MODE="default" ;; esac
  [[ "$QWEN4_MAX_CACHE_DISK" =~ ^([0-9]+[KkMmGg]?)?$ ]] || QWEN4_MAX_CACHE_DISK=""
  [[ "$QWEN4_MODEL_ID" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || QWEN4_MODEL_ID="local/qwen4"
  # A stale path from a disconnected or removed model must not hide the shared copy.
  if [ -z "$QWEN4_DRAFT_DIR" ] || { [ "$QWEN4_DRAFT_DIR" != "$shared" ] &&
      ! qwen4_draft_ok "$QWEN4_DRAFT_DIR" && qwen4_draft_ok "$shared"; }; then
    QWEN4_DRAFT_DIR="$shared"
  fi
}

qwen4_set_config() {
  local key="$1" val="$2" tmp
  case "$val" in *\"*|*$'\n'*) qwen4_die "$(locopus_text 'The path or setting contains a quote or newline. Rename the file or folder and retry.')" ;; esac
  mkdir -p "$QWEN4_HOME" || return 1
  (
    tmp="$(mktemp "$QWEN4_CONFIG.XXXXXX")" || exit 1
    trap 'rm -f "$tmp"' EXIT
    { [ -f "$QWEN4_CONFIG" ] && grep -v "^$key=" "$QWEN4_CONFIG"; printf '%s="%s"\n' "$key" "$val"; } > "$tmp" &&
      mv "$tmp" "$QWEN4_CONFIG"
  )
}

# Projectors and legacy DFlash2 installations live beside the main model.
qwen4_store_dir() {
  if [ -n "${QWEN4_STORE:-}" ]; then printf '%s' "$QWEN4_STORE"
  elif [ -d "$QWEN4_MODEL_PATH" ]; then printf '%s' "$QWEN4_MODEL_PATH"
  elif [ -n "$QWEN4_MODEL_PATH" ]; then dirname "$QWEN4_MODEL_PATH"
  else printf '%s' "$QWEN4_HOME/drafts"; fi
}

qwen4_add_file_record() {
  local path="${1//%/%25}" record rest="${QWEN4_FILE_RECORDS}|" records
  path="${path//|/%7C}"
  records="$2 $path"
  while [ -n "$rest" ]; do
    record="${rest%%|*}"; rest="${rest#*|}"
    [ -n "$record" ] && [ "${record#* }" != "$path" ] || continue
    records="$records|$record"
  done
  qwen4_set_config QWEN4_FILE_RECORDS "$records" || return 1
  QWEN4_FILE_RECORDS="$records"
}

# Legacy paths cannot establish ownership. Pass recorded fingerprints to Cleanup.
qwen4_owned_files() {
  local record path rest="${QWEN4_FILE_RECORDS}|"
  while [ -n "$rest" ]; do
    record="${rest%%|*}"; rest="${rest#*|}"
    case "$record" in *" "/*) ;; *) continue ;; esac
    path="${record#* }"; path="${path//%7C/|}"; path="${path//%25/%}"
    case "$path" in "$QWEN4_HOME"/*) continue ;; esac
    case "$path" in
      "$HOME/Models/DFlash2"|*/Qwen4-35B-A3B-DFlash2|*/mmproj-Qwen4-35B-A3B-F16.gguf|*/Muse-Glimmer-1.5-30B-INT4-assistant|*/Inkling-2-Mini-DFlash2)
        printf '%s|%s\n' "${record%% *}" "$path" ;;
    esac
  done
  return 0
}

# Tighten known files from earlier versions after making their directory private.
locopus_secure_logs() (
  umask 077
  local file base failed=0
  local files=()
  case "$QWEN4_LOG_DIR" in /|"$HOME"|"$HOME/Library"|"$HOME/Library/Logs"|*/.|*/..) return 1 ;; esac
  [ ! -L "$QWEN4_LOG_DIR" ] || return 1
  mkdir -p "$QWEN4_LOG_DIR" || return 1
  [ ! -L "$QWEN4_LOG_DIR" ] && [ -d "$QWEN4_LOG_DIR" ] && [ -O "$QWEN4_LOG_DIR" ] || return 1
  chmod 700 "$QWEN4_LOG_DIR" && chmod -N "$QWEN4_LOG_DIR" || return 1
  for base in "$QWEN4_LAUNCHER_LOG" "$QWEN4_SERVER_LOG" "$QWEN4_INSTALL_LOG" "$QWEN4_CLAUDE_UPDATE_LOG"; do
    for file in "$base" "$base.1" "$base.lock"; do
      if [ -L "$file" ]; then failed=1; continue; fi
      [ -e "$file" ] || continue
      if [ -f "$file" ] && [ -O "$file" ] && [ "$(stat -f %l "$file")" = 1 ]; then
        files+=("$file")
      else
        failed=1
      fi
    done
  done
  if [ "${#files[@]}" -gt 0 ]; then
    chmod 600 "${files[@]}" && chmod -N "${files[@]}" || return 1
  fi
  return "$failed"
)

locopus_prepare_log() (
  locopus_secure_logs || return 1
  [ -f "$1" ] && return 0
  umask 077
  set -o noclobber
  { : > "$1"; } 2>/dev/null || { [ -f "$1" ] && [ ! -L "$1" ] && [ -O "$1" ]; }
)

locopus_write_log() {
  locopus_secure_logs || return 1
  /usr/bin/perl "$QWEN4_ROOT/lib/log-writer.pl" "$1"
}

qwen4_log() {
  printf '%s [%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "${QWEN4_COMPONENT:-locopus}" "$*" |
    locopus_write_log "$QWEN4_LAUNCHER_LOG" 2>/dev/null || true
}
qwen4_warn() { printf '⚠️  %s\n' "$(locopus_text "$*")" >&2; qwen4_log "WARN: $*"; }
qwen4_die()  { printf '❌ %s\n' "$(locopus_text "$1")" >&2; qwen4_log "ERROR: $1"; exit "${2:-1}"; }

# Return the first model shard without writing configuration.
qwen4_validate_model() {
  local path="$1" missing lower
  case "$path" in *\"*|*$'\n'*|*$'\r'*) qwen4_die "$(locopus_text 'The path contains a quote or newline.')" ;; esac
  if [ -d "$path" ]; then
    path="$(cd -- "$path" && pwd)" || qwen4_die "$(locopus_printf 'Could not open the model folder: %s' "$1")"
    case "$(basename "$path" | tr '[:upper:]' '[:lower:]')" in *dflash*) qwen4_die "$(locopus_text 'Choose the base model instead of DFlash2.')" ;; esac
    if ! qwen4_mlx_model_ok "$path"; then
      local file first="" name
      for file in "$path"/*.[Gg][Gg][Uu][Ff]; do
        [ -f "$file" ] || continue
        name="$(basename "$file" | tr '[:upper:]' '[:lower:]')"
        case "$name" in
          mmproj*|*-mmproj*|mtp-*|*-mtp-*|*-mtp.gguf|*dflash*) continue ;;
          *-00001-of-?????.gguf) ;;
          *-?????-of-?????.gguf) continue ;;
        esac
        [ -z "$first" ] || qwen4_die "$(locopus_text 'The folder contains multiple models. Choose the GGUF file you want to use.')"
        first="$file"
      done
      [ -n "$first" ] || qwen4_die "$(locopus_printf 'Choose an MLX folder or a GGUF shard set: %s' "$path")"
      qwen4_validate_model "$first"
      return $?
    fi
  else
    [ -f "$path" ] || qwen4_die "$(locopus_printf 'File not found: %s' "$path")"
    lower="$(basename "$path" | tr '[:upper:]' '[:lower:]')"
    case "$lower" in *.gguf) ;; *) qwen4_die "$(locopus_printf 'Choose a GGUF model file or MLX folder: %s' "$path")" ;; esac
    case "$lower" in mmproj*|*-mmproj*|mtp-*|*-mtp-*|*-mtp.gguf|*dflash*) qwen4_die "$(locopus_text 'This is an auxiliary file. Choose the base model GGUF weights.')" ;; esac
    case "$path" in
      *-[0-9][0-9][0-9][0-9][0-9]-of-[0-9][0-9][0-9][0-9][0-9].gguf)
        path="$(printf '%s' "$path" | sed -E 's/-[0-9]{5}-of-([0-9]{5})\.gguf$/-00001-of-\1.gguf/')"
        [ -f "$path" ] || qwen4_die "$(locopus_printf 'The first model shard is missing: %s' "$path")" ;;
    esac
    [ "$(head -c 4 "$path")" = "GGUF" ] || qwen4_die "$(locopus_printf 'The file is damaged or has no GGUF header: %s' "$path")"
  fi
  missing="$(qwen4_missing_parts "$path")"
  [ -z "$missing" ] || qwen4_die "$(locopus_printf 'Model shards are missing:\n%s' "$missing")"
  printf '%s' "$path"
}

qwen4_volume_of() {
  case "$1" in
    /Volumes/*) local rest="${1#/Volumes/}"; printf '%s' "${rest%%/*}" ;;
    *) printf '' ;;
  esac
}

qwen4_mlx_model_ok() {
  local dir="$1" weights
  [ -d "$dir" ] && [ -f "$dir/config.json" ] || return 1
  # A DFlash2 draft has the same two files. A GGUF model can lie beside it.
  ! /usr/bin/grep -q '"DFlash2DraftModel"' "$dir/config.json" 2>/dev/null || return 1
  for weights in "$dir"/*.safetensors; do
    [ -f "$weights" ] && [ -s "$weights" ] && return 0
  done
  return 1
}

# Returns 0 for available, 2 for an offline volume, 3 for a missing model, and 4 for an unset path.
qwen4_check_model() {
  [ -n "$QWEN4_MODEL_PATH" ] || return 4
  local vol; vol="$(qwen4_volume_of "$QWEN4_MODEL_PATH")"
  if [ -n "$vol" ] && [ ! -d "/Volumes/$vol" ]; then return 2; fi
  if [ -f "$QWEN4_MODEL_PATH" ] || qwen4_mlx_model_ok "$QWEN4_MODEL_PATH"; then return 0; fi
  return 3
}

qwen4_model_problem_text() {
  local vol; vol="$(qwen4_volume_of "$QWEN4_MODEL_PATH")"
  case "$1" in
    2) locopus_printf 'Connect the drive named %s. It contains the model.' "$vol" ;;
    3)
      case "$QWEN4_MODEL_PATH" in *.[Gg][Gg][Uu][Ff]) locopus_printf 'The model file was not found:\n' ;; *) locopus_printf 'The MLX weights folder was not found:\n' ;; esac
      locopus_printf '%s\nCheck the path in Model and engine in Locopus Settings.' "$QWEN4_MODEL_PATH" ;;
    4) locopus_printf 'Choose a model in setup or in Model and engine in Locopus Settings.' ;;
  esac
}

qwen4_missing_parts() {
  local shard="$1" candidate base total ext i part
  if [ -d "$shard" ]; then
    for candidate in "$shard"/*-[0-9][0-9][0-9][0-9][0-9]-of-[0-9][0-9][0-9][0-9][0-9].safetensors; do
      if [ -f "$candidate" ]; then shard="$candidate"; break; fi
    done
    [ "$shard" != "$1" ] || return 0
  fi
  case "${shard##*/}" in
    *-[0-9][0-9][0-9][0-9][0-9]-of-[0-9][0-9][0-9][0-9][0-9].gguf|\
    *-[0-9][0-9][0-9][0-9][0-9]-of-[0-9][0-9][0-9][0-9][0-9].safetensors) ;;
    *) return 0 ;;
  esac
  base="${shard%-?????-of-*}"
  ext="${shard##*.}"
  total="${shard##*-of-}"; total="${total%.*}"
  for ((i = 1; i <= 10#$total; i++)); do
    part="$(printf '%s-%05d-of-%s.%s' "$base" "$i" "$total" "$ext")"
    if [ ! -f "$part" ] || [ ! -s "$part" ]; then printf '%s\n' "$part"; fi
  done
}

qwen4_port_owner() {
  local pid cmd name
  pid="$(lsof -nP -t -iTCP:"$1" -sTCP:LISTEN 2>/dev/null | head -1)"
  [ -n "$pid" ] || return 0
  cmd="$(ps -p "$pid" -o command= 2>/dev/null)"
  case "$cmd" in
    *splash*|*server.server*) name="$(locopus_text 'Splash server')" ;;
    *) name="$(basename "$(ps -p "$pid" -o comm= 2>/dev/null)")" ;;
  esac
  printf '%s (pid %s)' "${name:-$(locopus_text 'unknown program')}" "$pid"
}

# This Mac's memory in GB.
qwen4_ram_gb() {
  printf '%s' "${QWEN4_TEST_MEM_GB:-$(( $(sysctl -n hw.memsize 2>/dev/null || echo 0) / 1073741824 ))}"
}

# Memory limits run from 12 GB to the Mac's memory minus 4 GB for macOS.
qwen4_memory_max() {
  local gb; gb="$(qwen4_ram_gb)"
  printf '%s' $(( gb > 16 ? gb - 4 : 12 ))
}

# The first free port from 8000 to 8099.
qwen4_free_port() {
  local p
  for ((p = 8000; p < 8100; p++)); do
    [ -n "$(qwen4_port_owner "$p")" ] || { printf '%s' "$p"; return 0; }
  done
  return 1
}

# The oMLX app starts its own server, on port 8000 by default, when it opens (oMLX Settings >
# Server > "Automatically start server on launch"). 0 when that server holds the port.
qwen4_port_omlx_app() {
  local pid parent
  pid="$(lsof -nP -t -iTCP:"$1" -sTCP:LISTEN 2>/dev/null | head -1)"
  [ -n "$pid" ] || return 1
  parent="$(ps -p "$pid" -o ppid= 2>/dev/null | tr -d ' ')"
  [[ "$parent" =~ ^[1-9][0-9]*$ ]] || return 1
  [[ "$(ps -p "$parent" -o comm= 2>/dev/null)" = */oMLX.app/Contents/MacOS/oMLX ]]
}

qwen4_now() { date +%s; }
qwen4_fmt_duration() {
  local s="$1"
  if [ "$s" -ge 60 ]; then locopus_printf '%d min %02d sec' $((s / 60)) $((s % 60)); else locopus_printf '%d sec' "$s"; fi
}
