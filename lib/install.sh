#!/bin/bash
# Log progress in launcher.log and captured external tool output in install.log.
#
# Test overrides isolate installation from the real Mac and its tools.
# QWEN4_TEST_ARCH, QWEN4_TEST_CHIP, QWEN4_TEST_MACOS and QWEN4_TEST_MEM_GB supply hardware fixtures.
# QWEN4_TEST_PATH replaces PATH with stub commands.
# QWEN4_TEST_SEARCH_ROOTS supplies a colon-separated list of model search roots.
# QWEN4_BUILD_APPS replaces the app builder.
# QWEN4_SEARCH_TIMEOUT sets the search deadline in seconds.

QWEN4_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export QWEN4_ROOT
export LOCOPUS_INSTALL=1
# shellcheck source=common.sh
. "$QWEN4_ROOT/lib/common.sh"
. "$QWEN4_ROOT/lib/draft.sh"
. "$QWEN4_ROOT/lib/server.sh"
. "$QWEN4_ROOT/lib/session.sh"
. "$QWEN4_ROOT/lib/engine-update.sh"

if [ -n "${QWEN4_TEST_PATH:-}" ]; then PATH="$QWEN4_TEST_PATH"; fi
export PATH QWEN4_HOME QWEN4_LOG_DIR
QWEN4_COMPONENT="install"
QWEN4I_TMP=""
QWEN4I_AUX_STAGE=""
QWEN4I_APP_STAGE=""
QWEN4I_APP_PREVIOUS=""
QWEN4I_LIVE_CONFIG=""
QWEN4I_CONFIG_EXISTED=no
QWEN4I_KEEP_STAGE=no
. "$QWEN4_ROOT/lib/installer-bridge.sh"
QWEN4I_STEPS=12
QWEN4I_STEP=0
QWEN4I_BG_PID=""
QWEN4I_BG_PIDS=()
QWEN4I_INTERRUPTED=0
QWEN4I_FOUND=()
QWEN4I_CUT_ROOTS=()
QWEN4I_APPS_DIR=""
QWEN4I_NEW_PROGRAMS=""
QWEN4I_SPLASH_VER=""
QWEN4I_LLAMA_VER=""
GIB=1073741824

OPT_MODEL=""; OPT_APPS_DIR=""; OPT_DRAFT_DIR=""; OPT_OMLX_MTP=""; OPT_OMLX_TRUST=""

usage() {
  locopus_shell_help Installer && return 0
  cat <<'EOF'
Locopus setup — Claude Code running with a local model

  --json --model PATH [--engine splash|omlx|llama|mtp]  install Locopus
  --check-mac-json   check Mac requirements without making changes
  --models-json      discover models and print one JSON object per line
  --check-model-json PATH  check a file or folder without saving it
  --apps-dir DIRECTORY     set the application destination
  --omlx-mtp auto|1-8|off    Lightning MTP depth
  --omlx-trust on|off      allow this model to run its local Python code
  --draft-dir DIRECTORY    use an existing DFlash2 model
  --help                   show this help

Data: QWEN4_HOME (default: ~/Library/Application Support/Locopus).
Logs: ~/Library/Logs/Locopus/.
EOF
}

qwen4i_kill_bg() {
  local p
  for p in ${QWEN4I_BG_PID:+"$QWEN4I_BG_PID"} ${QWEN4I_BG_PIDS[@]+"${QWEN4I_BG_PIDS[@]}"}; do
    pkill -TERM -P "$p" 2>/dev/null
    kill -TERM "$p" 2>/dev/null
  done
  QWEN4I_BG_PID=""; QWEN4I_BG_PIDS=()
}

qwen4i_on_exit() {
  local rc=$?
  qwen4i_kill_bg
  if [ "$QWEN4I_KEEP_STAGE" = no ]; then
    [ -z "$QWEN4I_TMP" ] || rm -rf "$QWEN4I_TMP" 2>/dev/null
    [ -z "$QWEN4I_APP_STAGE" ] || rm -rf "$QWEN4I_APP_STAGE" 2>/dev/null
  fi
  [ -z "$QWEN4I_AUX_STAGE" ] || rm -rf "$QWEN4I_AUX_STAGE" 2>/dev/null
  if [ "$QWEN4I_JSON" = 1 ] && [ "$rc" != 0 ]; then
    [ "$QWEN4I_INTERRUPTED" = 0 ] || QWEN4I_ERROR=CANCELLED
    [ "$rc" != 2 ] || QWEN4I_ERROR=ARGUMENTS
    qwen4i_event failed "${QWEN4I_ERROR:-$(printf '%s' "${QWEN4I_PHASES[$QWEN4I_STEP]}" | tr 'a-z' 'A-Z')}"
  fi
  exit "$rc"
}

qwen4i_on_signal() {
  trap - INT TERM HUP
  qwen4i_kill_bg
  if [ -t 1 ]; then printf '\r\033[K\n'; else printf '\n'; fi
  qwen4_log "$(printf 'setup cancelled by the user (step %s)' "$QWEN4I_STEP")"
  QWEN4I_INTERRUPTED=1
  exit 130
}

# Record unexpected failures without exposing trace output in the installer UI.
qwen4i_on_err() { [ "${BASH_SUBSHELL:-0}" -eq 0 ] && qwen4_log "$(printf 'debug: command returned %s (line %s): %s' "$1" "$2" "$3")"; return 0; }

set -E
trap 'qwen4i_on_err $? $LINENO "$BASH_COMMAND"' ERR
trap qwen4i_on_exit EXIT
trap qwen4i_on_signal INT TERM HUP

qwen4i_step() {
  qwen4i_complete_step
  QWEN4I_STEP=$((QWEN4I_STEP + 1))
  qwen4i_event started ""
  locopus_printf '\n━━ Step %d of %d: %s ━━\n' "$QWEN4I_STEP" "$QWEN4I_STEPS" "$1"
  qwen4_log "$(printf 'Step %s of %s: %s' "$QWEN4I_STEP" "$QWEN4I_STEPS" "$1")"
}
qwen4i_ok()   { printf '✅ %s\n' "$*"; qwen4_log "OK: $*"; }
qwen4i_fail() { printf '❌ %s\n' "$*"; qwen4_log "FAIL: $*"; }
qwen4i_info() { printf '   %s\n' "$*"; }
qwen4i_run_quiet() {
  local msg="$1" out="$2" frames i=0 start rc
  shift 2
  frames=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
  qwen4_log "$(printf 'running: %s' "$*")"
  printf '\n=== %s: %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" | locopus_write_log "$QWEN4_INSTALL_LOG" || return 1
  (umask 077; : > "$out") || return 1
  start="$(qwen4_now)"
  "$@" > "$out" 2>&1 < /dev/null &
  QWEN4I_BG_PID=$!
  if [ -t 1 ]; then
    while kill -0 "$QWEN4I_BG_PID" 2>/dev/null; do
      i=$(( (i + 1) % 10 ))
      printf '\r\033[K   %s %s · %s' "${frames[$i]}" "$msg" "$(qwen4_fmt_duration $(( $(qwen4_now) - start )))"
      sleep 0.2
    done
    printf '\r\033[K'
  else
    printf '   %s…\n' "$msg"
  fi
  wait "$QWEN4I_BG_PID" && rc=0 || rc=$?
  QWEN4I_BG_PID=""
  locopus_write_log "$QWEN4_INSTALL_LOG" < "$out" 2>/dev/null
  qwen4_log "$(printf 'exited with status %s: %s' "$rc" "$*")"
  return $rc
}

qwen4i_abs() { case "$1" in /*) printf '%s' "$1" ;; *) printf '%s/%s' "$PWD" "$1" ;; esac; }
qwen4i_size() { stat -L -f %z "$1" 2>/dev/null || echo 0; }
qwen4i_tilde() { case "$1" in "$HOME"/*) printf '~/%s' "${1#"$HOME"/}" ;; *) printf '%s' "$1" ;; esac; }

qwen4i_model_parts() {
  local first="$1" base total i
  case "$first" in
    *-00001-of-[0-9][0-9][0-9][0-9][0-9].gguf)
      base="${first%-00001-of-*}"
      total="${first##*-of-}"; total="${total%.gguf}"
      i=1
      while [ "$i" -le "$((10#$total))" ]; do
        printf '%s-%05d-of-%s.gguf\n' "$base" "$i" "$total"
        i=$((i + 1))
      done ;;
    *) printf '%s\n' "$first" ;;
  esac
}

qwen4i_model_bytes() {
  local p total=0
  if [ -d "$1" ]; then
    for p in "$1"/*.safetensors; do [ -f "$p" ] && total=$((total + $(qwen4i_size "$p"))); done
    printf '%s' "$total"
    return
  fi
  while IFS= read -r p; do total=$((total + $(qwen4i_size "$p"))); done < <(qwen4i_model_parts "$1")
  printf '%s' "$total"
}

# Use the mount type to recognize volumes backed by SMB, AFP, NFS or WebDAV.
qwen4i_is_network() {
  local p="$1" fs mp
  while IFS=' ' read -r fs mp; do
    case "$fs" in smbfs|afpfs|nfs|webdav|cifs) ;; *) continue ;; esac
    case "$p" in "$mp"|"$mp"/*) return 0 ;; esac
  done < <(mount 2>/dev/null | sed -n 's/^.* on \(\/.*\) (\([a-z0-9_]*\)[,)].*$/\2 \1/p')
  return 1
}

# Record only programs installed by this installer for optional removal.
qwen4i_mark_installed() {
  QWEN4I_NEW_PROGRAMS="$QWEN4I_NEW_PROGRAMS $1"
  locopus_mark_installed "$1"
}

# Step 1. Mac requirements
qwen4i_check_mac() {
  local fail=0 hard=0 arch chip="" ver major rest minor mem
  local cpu_ok=false chip_ok=false os_ok=false ram_ok=false splash_supported=false
  qwen4i_step "$(locopus_text 'Checking this Mac')"

  if [ -n "${QWEN4_TEST_ARCH:-}" ]; then arch="$QWEN4_TEST_ARCH"; qwen4_log "TEST: arch=$arch"
  else
    arch="$(uname -m)"
    # A Terminal running under Rosetta can report x86_64 on Apple Silicon.
    [ "$arch" != arm64 ] && [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ] && arch=arm64
  fi
  qwen4_log "arch: $arch"
  if [ "$arch" = arm64 ]; then
    cpu_ok=true
    qwen4i_ok "$(locopus_text 'Apple silicon processor detected.')"
  else
    qwen4i_fail "$(locopus_text 'This Locopus build requires Apple silicon.')"
    fail=1; hard=1
  fi

  if [ "$cpu_ok" = true ]; then
    chip="$(qwen4_mac_chip)"
    qwen4_log "chip: $chip"
    if [[ "$chip" =~ ^Apple[[:space:]]+M[0-9]+ ]]; then
      chip_ok=true
      qwen4i_ok "$(locopus_printf 'Compatible chip: %s.' "$chip")"
    else
      qwen4_warn "$(locopus_printf 'Could not identify the chip (%s).' "${chip:-$(locopus_text unknown)}")"
    fi
    if qwen4_splash_supported "$chip"; then splash_supported=true; fi
  fi

  if [ -n "${QWEN4_TEST_MACOS:-}" ]; then ver="$QWEN4_TEST_MACOS"; qwen4_log "TEST: macos=$ver"
  else ver="$(sw_vers -productVersion 2>/dev/null)"; fi
  qwen4_log "macOS: $ver"
  major="${ver%%.*}"
  case "$ver" in *.*) rest="${ver#*.}"; minor="${rest%%.*}" ;; *) minor=0 ;; esac
  case "$major$minor" in
    ''|*[!0-9]*)
      qwen4_warn "$(locopus_printf 'Could not detect macOS (%s). Splash requires macOS 26.4 or later.' "${ver:-$(locopus_text unknown)}")" ;;
    *)
      if [ "$((10#$major))" -gt 26 ] || { [ "$((10#$major))" -eq 26 ] && [ "$((10#$minor))" -ge 4 ]; }; then
        os_ok=true
        qwen4i_ok "$(locopus_printf 'macOS %s meets the minimum of 26.4.' "$ver")"
      else
        qwen4i_fail "$(locopus_printf 'macOS %s is too old. Open System Settings → General → Software Update and upgrade to macOS 26.4 or later.' "$ver")"
        fail=1
      fi ;;
  esac

  if [ -n "${QWEN4_TEST_MEM_GB:-}" ]; then mem="$QWEN4_TEST_MEM_GB"; qwen4_log "TEST: mem=$mem"
  else mem="$(( $(sysctl -n hw.memsize 2>/dev/null || echo 0) / GIB ))"; fi
  qwen4_log "RAM: $mem GB"
  case "$mem" in ''|*[!0-9]*) mem=0 ;; esac
  if [ "$mem" -ge 32 ]; then
    ram_ok=true
    qwen4i_ok "$(locopus_printf '%s GB of memory meets the requirement.' "$mem")"
  else
    qwen4i_fail "$(locopus_printf 'This setup requires 32 GB of memory. The Mac has %s GB.' "$mem")"
    fail=1; hard=1
  fi

  if [ "$1" = --check-mac-json ]; then
    printf '{"chip":%s,"version":%s,"gigabytes":%s,"checks":[%s,%s,%s,%s],"splashSupported":%s}\n' \
      "$(_locopus_json_string "$chip")" "$(_locopus_json_string "$ver")" "$((10#$mem))" \
      "$cpu_ok" "$chip_ok" "$os_ok" "$ram_ok" "$splash_supported" >&3
    return 0
  fi
  if [ "$hard" = 1 ]; then
    qwen4_die "$(locopus_text 'This Mac does not meet the requirements for this build of Locopus.')"
  fi
  [ "$fail" = 0 ] || qwen4_die "$(locopus_text 'Update macOS, then return to Locopus setup and select Retry.')"
  if [ "$OPT_ENGINE" = splash ] && [ "$splash_supported" = false ]; then
    QWEN4I_ERROR=SPLASH_HARDWARE
    qwen4_die "$(locopus_text 'Splash requires Apple M3 or later. Choose oMLX for MLX or llama.cpp for GGUF.')"
  fi
}

# Step 2. Homebrew
qwen4i_check_brew() {
  local brew
  qwen4i_step "$(locopus_text 'Homebrew (for Splash and llama.cpp)')"
  [ "$OPT_ENGINE" != omlx ] || return 0
  brew="$(command -v brew 2>/dev/null)" || brew=""
  if [ -n "$brew" ]; then
    qwen4_log "brew: $brew ($("$brew" --version 2>/dev/null | head -1))"
    qwen4i_ok "$(locopus_text 'Homebrew is already installed.')"
    return 0
  fi
  qwen4_log 'brew: not found'
  local engine_bin
  if qwen4_is_llama "$OPT_ENGINE"; then engine_bin="$(qwen4_llama_bin)"
  else engine_bin="$(qwen4_splash_bin)"; fi
  if [ -n "$engine_bin" ]; then
    qwen4i_ok "$(locopus_text 'The selected program is installed. Setup can continue without Homebrew.')"
    return 0
  fi
  qwen4i_fail "$(locopus_text 'Homebrew is missing.')"
  locopus_shell_help Homebrew || cat <<'EOF'

   Homebrew installs the selected engine. To install Homebrew:

   1. Copy this command:

      /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"

   2. Paste it in Terminal and press Return.
   3. Enter the password you use to sign in to your Mac if Homebrew asks for it.
      Terminal does not display password characters while you type.
   4. When Homebrew finishes, return to Locopus setup and select Retry.
EOF
  qwen4_log 'brew: displayed installation instructions and paused'
  exit 1
}

# Step 3. Splash
qwen4i_check_splash() {
  local splash brew ver
  qwen4i_step "$(locopus_text 'Splash inference engine')"
  [ "$OPT_ENGINE" = splash ] || return 0
  splash="$(qwen4_splash_bin)" || splash=""
  if [ -z "$splash" ]; then
    brew="$(command -v brew 2>/dev/null)" || brew=""
    [ -n "$brew" ] || qwen4_die "$(locopus_text 'Install Homebrew for Splash, then retry in Locopus setup.')"
    qwen4i_info "$(locopus_text 'Installing Splash with Homebrew. This usually takes 1–3 minutes.')"
    if ! qwen4i_run_quiet "$(locopus_text 'Installing Splash')" "$QWEN4I_TMP/brew-splash.out" "$brew" install incoai/tap/splash; then
      qwen4i_fail "$(locopus_text 'Could not install Splash.')"
      qwen4i_info "$(locopus_text 'Check your internet connection, then retry setup.')"
      qwen4_die "$(locopus_text 'Splash is missing.')"
    fi
    hash -r
    qwen4i_mark_installed splash
    locopus_drop_downloads splash
    splash="$(qwen4_splash_bin)" || splash=""
    [ -n "$splash" ] || qwen4_die "$(locopus_text 'Homebrew finished but Splash could not be found. Retry setup.')"
  fi
  ver="$("$splash" --version 2>/dev/null | head -1)"
  qwen4_log "splash: $splash ($ver)"
  if [ -z "$ver" ]; then
    qwen4i_fail "$(locopus_text 'Splash is installed but could not start.')"
    qwen4_die "$(locopus_text 'Run brew reinstall incoai/tap/splash in Terminal, then retry setup.')"
  fi
  QWEN4I_SPLASH_VER="$ver"
  qwen4i_ok "$(locopus_printf 'Splash is ready (%s).' "$ver")"
}

# Step 4. llama.cpp
qwen4i_check_llama() {
  local llama brew ver
  qwen4i_step "$(locopus_text 'llama.cpp inference engine for GGUF')"
  qwen4_is_llama "$OPT_ENGINE" || return 0
  llama="$(qwen4_llama_bin)" || llama=""
  if [ -z "$llama" ]; then
    brew="$(command -v brew 2>/dev/null)" || brew=""
    [ -n "$brew" ] || qwen4_die "$(locopus_text 'Installing llama.cpp requires Homebrew.')"
    qwen4i_run_quiet "$(locopus_text 'Installing llama.cpp')" "$QWEN4I_TMP/brew-llama.out" "$brew" install llama.cpp ||
      qwen4_die "$(locopus_text 'Could not install llama.cpp. Check your connection and retry.')"
    hash -r
    llama="$(qwen4_llama_bin)" || llama=""
    [ -n "$llama" ] || qwen4_die "$(locopus_text 'Homebrew finished but llama-server could not be found.')"
    qwen4i_mark_installed llama
    locopus_drop_downloads llama.cpp
  fi
  ver="$("$llama" --version 2>&1 < /dev/null | grep -m1 -i version | sed 's/^version: *//')"
  [ -n "$ver" ] || qwen4_die "$(locopus_text 'llama.cpp is installed but could not start.')"
  qwen4_log "llama.cpp: $llama ($ver)"
  QWEN4I_LLAMA_VER="$ver"
  qwen4i_ok "$(locopus_printf 'llama.cpp is ready (%s).' "$ver")"
}

# Step 5. Claude Code
qwen4i_check_claude() {
  local claude ver installer response
  qwen4i_step "Claude Code"
  claude="$(qwen4_claude_bin)" || claude=""
  if [ -z "$claude" ]; then
    qwen4i_info "$(locopus_text 'Running the official Claude Code installer. This usually takes about a minute.')"
    qwen4i_info "$(locopus_text 'The installer sets up the standard Claude Code app. Your existing sign-in stays in place.')"
    qwen4i_info "$(locopus_text 'Locopus uses a separate Claude Code profile for local models.')"
    installer="$QWEN4I_TMP/claude-installer.sh"
    response="$QWEN4I_TMP/claude-download.out"
    if ! qwen4i_run_quiet "Downloading the Claude Code installer" "$response" \
      curl --disable --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
        --connect-timeout 15 --max-time 120 --output "$installer" --write-out '%{http_code}\n' https://claude.ai/install.sh ||
       [ "$(tail -n 1 "$response")" != 200 ] || [ ! -s "$installer" ] || ! /bin/bash -n "$installer"; then
      qwen4_die "Could not download a complete Claude Code installer."
    fi
    if ! qwen4i_run_quiet "$(locopus_text 'Installing Claude Code')" "$QWEN4I_TMP/claude-install.out" /bin/bash "$installer"; then
      qwen4i_fail "$(locopus_text 'Could not install Claude Code.')"
      qwen4i_info "$(locopus_text 'Check your internet connection, then retry setup.')"
      qwen4_die "$(locopus_text 'Claude Code is missing.')"
    fi
    hash -r
    qwen4i_mark_installed claude
    claude="$(qwen4_claude_bin)" || claude=""
    [ -n "$claude" ] || qwen4_die "$(locopus_printf 'The Claude Code installer finished but the executable was not found in %s. Retry in Locopus setup.' "$(qwen4i_tilde "$HOME/.local/bin")")"
  fi
  mkdir -m 700 "$QWEN4I_TMP/claude-probe" || return 1
  ver="$(CLAUDE_CONFIG_DIR="$QWEN4I_TMP/claude-probe" DISABLE_AUTOUPDATER=1 "$claude" --version 2>/dev/null < /dev/null | head -1)"
  qwen4_log "claude: $claude ($ver)"
  QWEN4I_CLAUDE_VER="$ver"
  if [ "$QWEN4I_JSON" = 1 ] && [ -z "$ver" ]; then exit 1; fi
  qwen4i_ok "$(locopus_printf 'Claude Code is ready%s.' "${ver:+ ($ver)}")"
}

# Step 6. Model
qwen4i_use_model() {
  local path out rc
  path="$(qwen4i_abs "$1")"
  out="$("$QWEN4_ROOT/bin/locopus" model "$path" 2>&1)" && rc=0 || rc=$?
  qwen4_log "$(printf 'locopus model: exit %s: %s' "$rc" "$(printf '%s' "$out" | tr '\n' ' ')")"
  if [ "$rc" -ne 0 ]; then
    qwen4i_fail "$(locopus_printf 'Model is incompatible: %s' "$(printf '%s' "$out" | sed 's/^❌ *//')")"
    return 1
  fi
  printf '%s\n' "$out" | grep -v "^$(locopus_text 'Model selected:')" | grep -v '^[[:space:]]*$' | sed 's/^/   /' || true
  qwen4_load_config
  qwen4i_ok "$(locopus_printf 'Model selected: %s' "$QWEN4_MODEL_PATH")"
  return 0
}

qwen4i_search_models() {
  local roots=() scanned=() timed_out=() r rest v i idx pid alive start elapsed timeout line base lower x dup frames f
  local unavailable=0 search_status=0
  local local_found=() net_found=()
  frames=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
  QWEN4I_FOUND=(); QWEN4I_CUT_ROOTS=()
  if [ -n "${QWEN4_TEST_SEARCH_ROOTS:-}" ]; then
    rest="$QWEN4_TEST_SEARCH_ROOTS:"
    while [ -n "$rest" ]; do r="${rest%%:*}"; rest="${rest#*:}"; [ -n "$r" ] && roots+=("$r"); done
  else
    for v in /Volumes/*; do
      [ -d "$v" ] && [ ! -L "$v" ] || continue
      case "${v#/Volumes/}" in "Macintosh HD"|"Macintosh HD - Data"|Recovery) continue ;; esac
      roots+=("$v")
    done
    for r in Downloads Documents Desktop Models models AI LLM .lmstudio/models .cache/lm-studio/models .cache/huggingface/hub; do
      [ -d "$HOME/$r" ] && roots+=("$HOME/$r")
    done
  fi
  qwen4_log "$(printf 'model search locations: %s' "${roots[*]}")"
  rm -rf "$QWEN4I_TMP/search"; mkdir -p "$QWEN4I_TMP/search"
  [ "${#roots[@]}" -gt 0 ] || return 0

  i=0
  for r in "${roots[@]}"; do
    [ -d "$r" ] || { unavailable=$((unavailable + 1)); continue; }
    dup=0
    for x in "${scanned[@]}"; do [ "$x" -ef "$r" ] && { dup=1; break; }; done
    [ "$dup" = 0 ] || continue
    scanned+=("$r")
    i=$((i + 1))
    printf '%s\n' "$r" > "$QWEN4I_TMP/search/$i.root"
    find -H "$r" -maxdepth 7 \( -name '.*' -o -name node_modules -o -name '*.app' -o -name '*.photoslibrary' \) -prune \
      -o \( \( -type f -o -type l \) -iname '*qwen4*35b*.gguf' \
      -o -type d -iname '*qwen4*35b*' ! -iname '*dflash*' \) -print > "$QWEN4I_TMP/search/$i.txt" 2>/dev/null &
    QWEN4I_BG_PIDS+=($!)
  done

  timeout="${QWEN4_SEARCH_TIMEOUT:-120}"
  start="$(qwen4_now)"; i=0
  while :; do
    alive=0
    for pid in "${QWEN4I_BG_PIDS[@]}"; do kill -0 "$pid" 2>/dev/null && alive=1; done
    [ "$alive" = 1 ] || break
    elapsed=$(( $(qwen4_now) - start ))
    if [ "$elapsed" -ge "$timeout" ]; then
      i=0
      for pid in "${QWEN4I_BG_PIDS[@]}"; do
        i=$((i + 1))
        if kill -0 "$pid" 2>/dev/null; then
          kill -TERM "$pid" 2>/dev/null
          timed_out[$((i - 1))]=yes
          QWEN4I_CUT_ROOTS+=("$(cat "$QWEN4I_TMP/search/$i.root")")
        fi
      done
      break
    fi
    if [ -t 1 ]; then
      i=$(( (i + 1) % 10 ))
      locopus_printf '\r\033[K   %s Searching for models… %s' "${frames[$i]}" "$(qwen4_fmt_duration "$elapsed")"
    fi
    sleep 0.3
  done
  for idx in "${!QWEN4I_BG_PIDS[@]}"; do
    wait "${QWEN4I_BG_PIDS[$idx]}" 2>/dev/null || {
      [ "${timed_out[$idx]:-}" = yes ] || unavailable=$((unavailable + 1))
    }
  done
  QWEN4I_BG_PIDS=()
  [ -t 1 ] && printf '\r\033[K'
  [ "${#QWEN4I_CUT_ROOTS[@]}" -gt 0 ] && qwen4_log "$(printf 'model search timed out in: %s' "${QWEN4I_CUT_ROOTS[*]}")"

  for f in "$QWEN4I_TMP"/search/*.txt; do
    [ -f "$f" ] || continue
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      if [ -d "$line" ]; then qwen4_mlx_model_ok "$line" || continue; fi
      base="$(basename "$line")"
      lower="$(printf '%s' "$base" | tr 'A-Z' 'a-z')"
      case "$lower" in mmproj*|*-mmproj*|mtp-*|*-mtp-*|*-mtp.gguf|*dflash*) continue ;; esac
      case "$lower" in
        *-[0-9][0-9][0-9][0-9][0-9]-of-[0-9][0-9][0-9][0-9][0-9].gguf)
          case "$lower" in *-00001-of-*) ;; *) continue ;; esac ;;
      esac
      dup=0
      for x in ${local_found[@]+"${local_found[@]}"} ${net_found[@]+"${net_found[@]}"}; do [ "$x" -ef "$line" ] && { dup=1; break; }; done
      [ "$dup" = 1 ] && continue
      if qwen4i_is_network "$line"; then net_found+=("$line"); else local_found+=("$line"); fi
    done < "$f"
  done
  QWEN4I_FOUND=(${local_found[@]+"${local_found[@]}"} ${net_found[@]+"${net_found[@]}"})
  qwen4_log "$(printf 'models found: %s' "${#QWEN4I_FOUND[@]}")"
  if [ "$unavailable" -gt 0 ]; then
    locopus_printf 'Could not read %s model search location(s).\n' "$unavailable" >&2
    search_status=3
  fi
  if [ "${#QWEN4I_CUT_ROOTS[@]}" -gt 0 ]; then
    locopus_printf 'Model search timed out at %s location(s).\n' "${#QWEN4I_CUT_ROOTS[@]}" >&2
    if [ "$search_status" -eq 3 ]; then search_status=5; else search_status=4; fi
  fi
  return "$search_status"
}

qwen4i_auxiliary_conflict() {
  QWEN4I_ERROR="$1"
  if [ "$1" = DRAFT_CONFLICT ]; then
    qwen4_die "$(locopus_printf 'Cannot verify DFlash2 in %s. Move the folder and retry setup.' "$2")"
  fi
  qwen4_die "$(locopus_printf '%s already exists and could not be verified. Move it or choose another model location.' "${2##*/}")"
}

# Splash drafts for every model. oMLX needs the draft of Muse Glimmer only.
qwen4i_wants_draft() {
  [ "$OPT_ENGINE" = splash ] || { [ "$OPT_ENGINE" = omlx ] && [ "$(qwen4_model_family)" = muse ]; }
}

# Step 8. Draft model
qwen4i_draft() {
  local dir record
  qwen4i_step "$(locopus_text 'Draft model for acceleration')"
  qwen4i_wants_draft || return 0
  if [ "$OPT_ENGINE" = splash ] && qwen4_needs_tokenizer; then
    QWEN4I_ERROR=TOKENIZER
    qwen4i_run_quiet "$(locopus_text 'Preparing the Splash tokenizer')" "$QWEN4I_TMP/tokenizer.out" qwen4_prepare_tokenizer ||
      qwen4_die "$(locopus_text 'Could not download or verify the Splash tokenizer. Check your connection and retry setup.')"
    QWEN4I_ERROR=""
  fi
  if qwen4_family_draft; then qwen4i_family_draft; return; fi
  if [ -n "$OPT_DRAFT_DIR" ]; then
    qwen4_set_config QWEN4_DRAFT_DIR "$OPT_DRAFT_DIR"
    QWEN4_DRAFT_DIR="$OPT_DRAFT_DIR"
    qwen4i_ok "$(locopus_printf 'Using the existing draft model: %s' "$OPT_DRAFT_DIR")"
    return 0
  fi
  qwen4_prepare_draft || qwen4_die "Could not save the DFlash2 installation record."
  if qwen4_draft_ok "$QWEN4_DRAFT_DIR"; then
    qwen4_set_config QWEN4_DRAFT_DIR "$QWEN4_DRAFT_DIR" || qwen4_die "Could not save the DFlash2 installation record."
    qwen4i_ok "$(locopus_printf 'The draft model is already installed (%s).' "$(qwen4i_tilde "$QWEN4_DRAFT_DIR")")"
    return 0
  fi
  dir="$(qwen4_default_draft_dir)"
  locopus_printf 'Splash needs a small draft model (about 790 MB from Hugging Face).\n'
  [ ! -e "$dir" ] && [ ! -L "$dir" ] || qwen4i_auxiliary_conflict DRAFT_CONFLICT "$dir"
  mkdir -p "${dir%/*}" &&
    QWEN4I_AUX_STAGE="$(mktemp -d "${dir%/*}/.locopus-draft.XXXXXX")" ||
    qwen4_die "Could not prepare a temporary DFlash2 directory."
  if ! qwen4_draft_download "$QWEN4I_AUX_STAGE" || ! qwen4_draft_ok "$QWEN4I_AUX_STAGE"; then
    qwen4i_fail "$(locopus_text 'Could not download the draft model.')"
    qwen4i_info "$(locopus_text 'Check your connection, then retry setup.')"
    qwen4_die "$(locopus_text 'The draft model is missing.')"
  fi
  record="$(qwen4i_size "$QWEN4I_AUX_STAGE/config.json"):$QWEN4_DRAFT_CONFIG_SHA256"
  record="$record,$(qwen4i_size "$QWEN4I_AUX_STAGE/$QWEN4_DRAFT_WEIGHTS"):$QWEN4_DRAFT_WEIGHTS_SHA256"
  if ! qwen4_rename "$QWEN4I_AUX_STAGE" "$dir"; then
    [ ! -e "$dir" ] && [ ! -L "$dir" ] || qwen4i_auxiliary_conflict DRAFT_CONFLICT "$dir"
    qwen4_die "Could not install Qwen4-35B-A3B-DFlash2."
  fi
  QWEN4I_AUX_STAGE=""
  qwen4_add_file_record "$dir" "$record" && qwen4_set_config QWEN4_DRAFT_DIR "$dir" ||
    qwen4_die "Could not save the DFlash2 installation record."
  QWEN4_DRAFT_DIR="$dir"
  qwen4i_ok "$(locopus_printf 'Verified and installed DFlash2 in %s.' "$(qwen4i_tilde "$dir")")"
}

# Muse Glimmer and Inkling: use a verified copy where it is, or download the pinned files beside the model.
qwen4i_family_draft() {
  local dir record hash size name family gb
  qwen4_family_draft || return 0
  family="$(qwen4_family_name "$QWEN4_MODEL_PATH")"
  gb="$(qwen4_family_draft_gb)"
  dir="$(qwen4_family_draft_dir)"
  qwen4_family_draft_ok "$dir" full || { dir="$(qwen4_find_family_draft)" && qwen4_family_draft_ok "$dir" full; } || dir=""
  if [ -n "$dir" ]; then
    qwen4_set_config "$QWEN4_FD_KEY" "$dir" || qwen4_die "Could not save the draft installation record."
    printf -v "$QWEN4_FD_KEY" '%s' "$dir"
    qwen4i_ok "$(locopus_printf 'The %s draft model is already installed (%s).' "$family" "$(qwen4i_tilde "$dir")")"
    return 0
  fi
  dir="$(qwen4_family_default_draft_dir)"
  [ ! -e "$dir" ] && [ ! -L "$dir" ] || qwen4i_auxiliary_conflict DRAFT_CONFLICT "$dir"
  mkdir -p "${dir%/*}" &&
    QWEN4I_AUX_STAGE="$(mktemp -d "${dir%/*}/.locopus-draft.XXXXXX")" ||
    qwen4_die "Could not prepare a temporary draft directory."
  locopus_printf 'Downloading the %s draft model (about %s GB from Hugging Face).\n' "$family" "$gb"
  if ! qwen4_family_draft_download "$QWEN4I_AUX_STAGE" || ! qwen4_family_draft_ok "$QWEN4I_AUX_STAGE" full; then
    qwen4i_fail "$(locopus_text 'Could not download the draft model.')"
    qwen4i_info "$(locopus_text 'Check your connection, then retry setup.')"
    qwen4_die "$(locopus_text 'The draft model is missing.')"
  fi
  record=""
  while read -r hash size name; do record="${record}${record:+,}$size:$hash"; done < <(qwen4_family_draft_manifest)
  if ! qwen4_rename "$QWEN4I_AUX_STAGE" "$dir"; then
    [ ! -e "$dir" ] && [ ! -L "$dir" ] || qwen4i_auxiliary_conflict DRAFT_CONFLICT "$dir"
    qwen4_die "Could not install $QWEN4_FD_NAME."
  fi
  QWEN4I_AUX_STAGE=""
  qwen4_add_file_record "$dir" "$record" && qwen4_set_config "$QWEN4_FD_KEY" "$dir" ||
    qwen4_die "Could not save the draft installation record."
  printf -v "$QWEN4_FD_KEY" '%s' "$dir"
  qwen4i_ok "$(locopus_printf 'Verified and installed the %s draft in %s.' "$family" "$(qwen4i_tilde "$dir")")"
}

# Step 9. Credentials and settings
qwen4i_key() {
  local key
  qwen4i_step "$(locopus_text 'Local access key and settings')"
  if [ -z "$QWEN4_API_KEY" ]; then
    key="$(openssl rand -hex 24 2>/dev/null)"
    [ "${#key}" -eq 48 ] || qwen4_die "$(locopus_text 'Could not create a local access key.')"
    qwen4_set_config QWEN4_API_KEY "$key"
    QWEN4_API_KEY="$key"
    qwen4_log 'created a local access key'
    qwen4i_ok "$(locopus_text 'Created a local access key on this Mac.')"
  else
    qwen4i_ok "$(locopus_text 'The local access key is already set.')"
  fi
  qwen4_log "$(printf 'separate Claude Code profile: %s' "$QWEN4_CLAUDE_CONFIG_DIR")"
  qwen4i_vision
  qwen4i_ok "$(locopus_text 'Created a separate Claude Code profile for local models.')"
}

# Splash accepts F16 and BF16 vision projectors for GGUF.
qwen4i_vision() {
  local d f low found="" q8="" dst src record sum
  local name=mmproj-Qwen4-35B-A3B-F16.gguf
  if [ -d "$QWEN4_MODEL_PATH" ]; then
    [ "$OPT_ENGINE" != omlx ] || return 0
    qwen4i_ok "$(locopus_text 'Splash checks MLX image support when the model starts.')"
    return 0
  fi
  # Only Qwen4 projectors are searched for and copied; other models use one beside them.
  if ! qwen4_is_qwen4; then
    found="$(qwen4_projector_path)"
    if [ -n "$found" ]; then
      qwen4_set_config QWEN4_MMPROJ_PATH "$found"
      QWEN4_MMPROJ_PATH="$found"
      qwen4_log "$(printf 'vision projector: %s' "$found")"
      qwen4i_ok "$(locopus_text 'Found a vision projector. The engine checks image support at startup.')"
    else
      qwen4i_info "$(locopus_printf '%s runs as text only. For images, place its matching projector beside the model.' "$(qwen4_family_name "$QWEN4_MODEL_PATH")")"
    fi
    return 0
  fi
  dst="$(qwen4_store_dir)/$name"
  if { [ -e "$dst" ] || [ -L "$dst" ]; } && ! qwen4_projector_ok "$dst"; then
    qwen4i_auxiliary_conflict PROJECTOR_CONFLICT "$dst"
  fi
  found="$(qwen4_projector_path)"
  if [ -n "$found" ]; then
    qwen4i_ok "$(locopus_text 'Found a vision projector. The engine checks image support at startup.')"
    return 0
  fi
  d="$(dirname "$QWEN4_MODEL_PATH")"
  for f in "$d"/mmproj*.gguf "$d"/*-mmproj*.gguf; do
    [ -f "$f" ] || continue
    low="$(basename "$f" | tr '[:upper:]' '[:lower:]')"
    case "$low" in *q8*) q8="$f" ;; esac
  done
  if [ -z "$found" ] && { [ -z "${QWEN4_TEST_PATH:-}" ] || [ -n "${QWEN4_TEST_SEARCH_ROOTS:-}" ]; }; then
    local roots=() v r rest out="$QWEN4I_TMP/mmproj-search.txt"
    if [ -n "${QWEN4_TEST_SEARCH_ROOTS:-}" ]; then
      rest="$QWEN4_TEST_SEARCH_ROOTS:"
      while [ -n "$rest" ]; do r="${rest%%:*}"; rest="${rest#*:}"; [ -n "$r" ] && roots+=("$r"); done
    else
      for v in /Volumes/*; do
        [ -d "$v" ] && [ ! -L "$v" ] || continue
        case "${v#/Volumes/}" in "Macintosh HD"|"Macintosh HD - Data"|Recovery) continue ;; esac
        roots+=("$v")
      done
      for r in Downloads Documents Desktop Models models AI LLM; do [ -d "$HOME/$r" ] && roots+=("$HOME/$r"); done
    fi
    if [ "${#roots[@]}" -gt 0 ]; then
      mkdir -p "$QWEN4I_TMP"
      # Limit searches on slow network volumes to two minutes.
      qwen4i_run_quiet "$(locopus_text 'Searching for an F16 vision projector')" "$out" /usr/bin/perl -e 'alarm shift; exec @ARGV' 120 \
        /usr/bin/find "${roots[@]}" -maxdepth 7 \
        \( -name '.*' -prune \) -o \( -type f -ipath '*qwen4*35b*a3b*' \( -iname 'mmproj*f16*.gguf' -o -iname 'mmproj*bf16*.gguf' \) -print \) || true
      src="$(grep -E '\.gguf$' "$out" 2>/dev/null | while IFS= read -r l; do qwen4_projector_ok "$l" && { printf '%s' "$l"; break; }; done)"
      if [ -n "$src" ]; then
        if [ -e "$dst" ] || [ -L "$dst" ]; then
          qwen4_projector_ok "$dst" && cmp -s "$src" "$dst" ||
            qwen4i_auxiliary_conflict PROJECTOR_CONFLICT "$dst"
        else
          mkdir -p "${dst%/*}" &&
            QWEN4I_AUX_STAGE="$(mktemp -d "${dst%/*}/.locopus-projector.XXXXXX")" ||
            qwen4_die "Could not prepare a temporary vision projector file."
          local staged="$QWEN4I_AUX_STAGE/$name"
          qwen4i_run_quiet "$(locopus_text 'Copying the vision projector (about 0.9 GB)')" "$QWEN4I_TMP/mmproj-copy.out" /bin/cp "$src" "$staged" &&
            qwen4_projector_ok "$staged" ||
            qwen4_die "Could not copy $name."
          sum="$(/usr/bin/shasum -a 256 < "$staged")" || qwen4_die "Could not verify $name."
          record="$(qwen4i_size "$staged"):${sum%% *}"
          if ! qwen4_rename "$staged" "$dst"; then
            [ ! -e "$dst" ] && [ ! -L "$dst" ] || qwen4i_auxiliary_conflict PROJECTOR_CONFLICT "$dst"
            qwen4_die "Could not install $name."
          fi
          qwen4_add_file_record "$dst" "$record" || qwen4_die "Could not save the projector installation record."
          qwen4_log "Copied the vision projector."
        fi
        found="$dst"
      fi
    fi
  fi
  if [ -n "$found" ]; then
    qwen4_set_config QWEN4_MMPROJ_PATH "$found"
    QWEN4_MMPROJ_PATH="$found"
    qwen4_log "$(printf 'vision projector: %s' "$found")"
    qwen4i_ok "$(locopus_text 'Found a vision projector. The engine checks image support at startup.')"
  elif [ -n "$q8" ]; then
    qwen4i_info "$(locopus_text 'Splash supports text only with the current Q8_0 projector.')"
    qwen4i_info "$(locopus_text 'For image input, place a matching F16 or BF16 projector beside the model')"
    qwen4i_info "$(locopus_text 'and restart the engine.')"
  fi
}

# Step 10. Application
qwen4i_apps() {
  local dir builder out
  qwen4i_step "$(locopus_text 'Locopus application')"
  local bundle="${QWEN4_ROOT%/Contents/Resources/Tools}"
  if [ -n "$OPT_APPS_DIR" ]; then
    dir="$OPT_APPS_DIR"
  elif [ -f "$QWEN4_ROOT/.locopus-bundle" ] && { [ "$bundle" = "/Applications/$LOCOPUS_NAME.app" ] || [ "$bundle" = "$HOME/Applications/$LOCOPUS_NAME.app" ]; }; then
    dir="$(dirname "$bundle")"
  elif [ -w /Applications ]; then
    dir="/Applications"
  else
    dir="$HOME/Applications"
    qwen4i_info "$(locopus_text 'The shared Applications folder requires administrator access.')"
    qwen4i_info "$(locopus_printf 'Installing in your Applications folder: %s' "$(qwen4i_tilde "$dir")")"
  fi
  mkdir -p "$dir" 2>/dev/null && [ -w "$dir" ] || qwen4_die "$(locopus_printf 'Could not install the app. Check write access to %s.' "$dir")"
  dir="$(cd "$dir" && pwd)"
  QWEN4I_APPS_DIR="$dir"
  local target="$dir/$LOCOPUS_NAME.app"
  [ ! -L "$target" ] || qwen4_die "The application destination is a symbolic link."
  if [ -e "$target" ]; then
    QWEN4I_APP_PREVIOUS="$(stat -f '%d:%i' "$target")" || qwen4_die "Could not identify the installed app."
  fi

  builder="${QWEN4_BUILD_APPS:-$QWEN4_ROOT/app/build-apps.sh}"
  [ -f "$builder" ] || qwen4_die "$(locopus_printf 'App builder not found (%s). Download Locopus again.' "$builder")"
  qwen4_log "$(printf 'app builder: %s --dest %s' "$builder" "$dir")"
  QWEN4I_APP_STAGE="$(mktemp -d "$dir/.locopus-setup.XXXXXX")" ||
    qwen4_die "Could not prepare the application directory."
  out="$QWEN4I_TMP/build-apps.out"
  if [ -x "$builder" ]; then set -- "$builder"; else set -- /bin/bash "$builder"; fi
  if ! qwen4i_run_quiet "$(locopus_text 'Building the application')" "$out" "$@" --dest "$dir" --stage "$QWEN4I_APP_STAGE"; then
    qwen4i_fail "$(locopus_text 'Could not build the application.')"
    sed 's/^/   /' "$out" | tail -n 5
    qwen4_die "$(locopus_text 'The application build failed.')"
  fi
  if [ ! -d "$QWEN4I_APP_STAGE/$LOCOPUS_NAME.app" ]; then
    local current="$dir/$LOCOPUS_NAME.app"
    # Running the installed copy leaves the same verified app in place.
    if [ "$QWEN4_ROOT" != "$current/Contents/Resources/Tools" ] ||
       [ ! -f "$QWEN4_ROOT/.locopus-bundle" ]; then
      qwen4_die "The app builder did not produce Locopus.app."
    fi
  fi
  qwen4i_ok "$(locopus_printf 'The application is ready: %s' "$(qwen4i_tilde "$dir")")"
}

qwen4i_prepare_config() {
  QWEN4I_LIVE_CONFIG="$QWEN4_HOME/config.env"
  QWEN4_CONFIG="$QWEN4I_TMP/config.env"
  export LOCOPUS_SETUP_CONFIG="$QWEN4_CONFIG"
  [ ! -L "$QWEN4I_LIVE_CONFIG" ] || return 1
  if [ -e "$QWEN4I_LIVE_CONFIG" ]; then
    [ -f "$QWEN4I_LIVE_CONFIG" ] && cp -p "$QWEN4I_LIVE_CONFIG" "$QWEN4I_TMP/previous-config" &&
      cp -p "$QWEN4I_TMP/previous-config" "$QWEN4_CONFIG" || return 1
    QWEN4I_CONFIG_EXISTED=yes
  fi
}

qwen4i_finish_setup() {
  local app="$QWEN4I_APPS_DIR/$LOCOPUS_NAME.app" candidate="$QWEN4I_APP_STAGE/$LOCOPUS_NAME.app"
  local marker="$QWEN4_HOME/installation.complete" mark=no app_mode=exclusive config_mode=exclusive
  local app_moved=no config_moved=no
  if [ -n "$QWEN4I_APP_PREVIOUS" ]; then app_mode=swap; fi
  if [ "$QWEN4I_CONFIG_EXISTED" = yes ]; then config_mode=swap; fi
  if [ -f "$candidate/Contents/Resources/Tools/.locopus-bundle" ] ||
     { [ ! -d "$candidate" ] && [ -f "$app/Contents/Resources/Tools/.locopus-bundle" ]; }; then
    [ ! -L "$marker" ] || return 1
    if [ ! -f "$marker" ]; then
      (umask 077; touch "$QWEN4I_TMP/installation.complete") || return 1
      mark=yes
    fi
  fi
  qwen4_prepare_claude_config || return 1
  if [ "$config_mode" = swap ]; then
    [ ! -L "$QWEN4I_LIVE_CONFIG" ] && cmp -s "$QWEN4I_TMP/previous-config" "$QWEN4I_LIVE_CONFIG" || return 1
  else
    [ ! -e "$QWEN4I_LIVE_CONFIG" ] && [ ! -L "$QWEN4I_LIVE_CONFIG" ] || return 1
  fi
  [ -s "$QWEN4_CONFIG" ] || return 1
  # Finish the short sequence of renames before handling an interruption.
  trap '' INT TERM HUP
  if [ -d "$candidate" ]; then
    qwen4_rename "$candidate" "$app" "$app_mode" || return 1
    app_moved=yes
    if [ "$app_mode" = swap ] && [ "$(stat -f '%d:%i' "$candidate")" != "$QWEN4I_APP_PREVIOUS" ]; then
      qwen4_rename "$app" "$candidate" swap || QWEN4I_KEEP_STAGE=yes
      return 1
    fi
  fi
  if qwen4_rename "$QWEN4_CONFIG" "$QWEN4I_LIVE_CONFIG" "$config_mode"; then
    config_moved=yes
    if { [ "$config_mode" = exclusive ] ||
         cmp -s "$QWEN4I_TMP/previous-config" "$QWEN4_CONFIG"; } &&
       { [ "$mark" = no ] || qwen4_rename "$QWEN4I_TMP/installation.complete" "$marker"; }; then return 0; fi
  fi
  if [ "$config_moved" = yes ]; then
    qwen4_rename "$QWEN4I_LIVE_CONFIG" "$QWEN4_CONFIG" "$config_mode" || QWEN4I_KEEP_STAGE=yes
  fi
  if [ "$app_moved" = yes ]; then
    qwen4_rename "$app" "$candidate" "$app_mode" || QWEN4I_KEEP_STAGE=yes
  fi
  if [ "$QWEN4I_KEEP_STAGE" = yes ]; then
    qwen4_log "Setup rollback failed. Recovery files are in $QWEN4I_TMP and $QWEN4I_APP_STAGE."
  fi
  return 1
}

qwen4i_main() {
  case "$1" in
    --json) qwen4i_gui_begin; shift ;;
    --check-mac-json)
      qwen4_log() { :; }
      qwen4i_check_mac "$1" 3>&1 1>/dev/null; return $? ;;
    --check-model-json|--models-json)
      QWEN4I_TMP="$(mktemp -d "${TMPDIR:-/tmp}/locopus-search.XXXXXX")" || return 1
      qwen4i_probe "$@"; return $? ;;
    -h|--help) usage; return 0 ;;
    *) usage >&2; return 2 ;;
  esac
  while [ "$#" -gt 0 ]; do
    [ "$#" -ge 2 ] && [ -n "$2" ] || return 2
    case "$1" in
      --engine) case "$2" in splash|omlx|llama|mtp) OPT_ENGINE="$2" ;; *) return 2 ;; esac ;;
      --omlx-mtp) qwen4_valid_omlx_mtp "$2" || return 2; OPT_OMLX_MTP="$2" ;;
      --omlx-trust) case "$2" in on|off) OPT_OMLX_TRUST="$2" ;; *) return 2 ;; esac ;;
      --model) OPT_MODEL="$2" ;;
      --apps-dir) OPT_APPS_DIR="$(qwen4i_abs "$2")" ;;
      --draft-dir) OPT_DRAFT_DIR="$2" ;;
      *) return 2 ;;
    esac
    shift 2
  done
  [ -n "$OPT_MODEL" ] || return 2
  OPT_ENGINE="${OPT_ENGINE:-splash}"

  locopus_printf '\nLocopus setup\n'
  locopus_printf 'Locopus runs Claude Code with a local model on this Mac.\n'
  locopus_printf 'Setup checks this Mac, installs dependencies, finds the model and prepares the app.\n'

  qwen4_log "$(printf '===== setup starting; options: %s; project: %s; data: %s; logs: %s' "$*" "$QWEN4_ROOT" "$QWEN4_HOME" "$QWEN4_LOG_DIR")"
  [ "$(id -u)" != 0 ] || qwen4_die "$(locopus_text 'Open Locopus without sudo. Setup does not need an administrator password.')"
  if [ "$OPT_ENGINE" = splash ] && [ -n "$OPT_DRAFT_DIR" ] && ! qwen4_draft_ok "$OPT_DRAFT_DIR"; then
    qwen4_die "$(locopus_printf 'The DFlash2 folder %s needs config.json and model.safetensors. Omit --draft-dir to download it during setup.' "${OPT_DRAFT_DIR}")"
  fi
  locopus_prepare_log "$QWEN4_INSTALL_LOG" || qwen4_die "$(locopus_printf 'Could not prepare the installation log: %s' "$QWEN4_INSTALL_LOG")"
  mkdir -p "$QWEN4_HOME/tmp" && QWEN4I_TMP="$(mktemp -d "$QWEN4_HOME/tmp/install.XXXXXX")" || qwen4_die "$(locopus_printf 'Could not create the settings folder: %s' "$QWEN4_HOME")"
  qwen4i_prepare_config || qwen4_die "Could not prepare a separate installation configuration."
  qwen4_load_config

  qwen4i_check_mac
  QWEN4I_ERROR=MODEL
  OPT_MODEL="$(qwen4_validate_model "$(qwen4i_abs "$OPT_MODEL")")" || exit 1
  if [ "$OPT_ENGINE" = omlx ]; then
    [ -d "$OPT_MODEL" ] || { QWEN4I_ERROR=ENGINE; exit 1; }
  elif [ "$OPT_ENGINE" = mtp ]; then
    QWEN4I_ERROR=MTP
    if [ -n "$QWEN4_MODEL_PATH" ] && [ "$OPT_MODEL" != "$QWEN4_MODEL_PATH" ]; then QWEN4_MTP_PATH=""; fi
    QWEN4_MODEL_PATH="$OPT_MODEL" qwen4_can_mtp || exit 1
  elif [ "$OPT_ENGINE" = splash ] && ! qwen4_splash_fits "$OPT_MODEL"; then
    QWEN4I_ERROR=ENGINE
    qwen4_die "$(locopus_text "$QWEN4_NO_SPLASH_TEXT")"
  elif [ "$OPT_ENGINE" = llama ] && [ ! -f "$OPT_MODEL" ]; then
    QWEN4I_ERROR=ENGINE; exit 1
  fi
  QWEN4I_ERROR=""
  qwen4i_check_brew
  if [ "$OPT_ENGINE" = omlx ]; then
    QWEN4I_PHASES[3]=omlx
    qwen4i_step oMLX
    local omlx missing=0
    omlx="$(qwen4_omlx_bin)" || missing=1
    if [ $missing = 1 ] || ! qwen4_omlx_ok "$omlx"; then
      qwen4i_run_quiet "$(locopus_text 'Downloading and installing oMLX (about 400 MB)')" "$QWEN4I_TMP/omlx.out" locopus_install_omlx &&
        omlx="$(qwen4_omlx_bin)" && qwen4_omlx_ok "$omlx" ||
        qwen4_die "$(locopus_text 'Could not install oMLX. Check your connection and free space (about 3 GB), quit oMLX if it is open, then retry.')"
      [ $missing = 0 ] || qwen4i_mark_installed omlx
    fi
    QWEN4I_OMLX_VER="$("$omlx" --version 2>/dev/null | head -1)"
  else
    qwen4i_check_splash
  fi
  qwen4i_check_llama
  qwen4i_check_claude
  qwen4i_step "$(locopus_text Model)"
  qwen4i_use_model "$OPT_MODEL" || exit 1
  qwen4i_step "$(locopus_text 'Model location')"
  QWEN4I_ERROR=ENGINE
  "$QWEN4_ROOT/bin/locopus" engine "$OPT_ENGINE" || exit 1
  qwen4_load_config
  [ "$QWEN4_ENGINE" = "$OPT_ENGINE" ] || exit 1
  if [ "$OPT_ENGINE" = omlx ]; then
    [ -z "$OPT_OMLX_MTP" ] || qwen4_set_config QWEN4_OMLX_MTP "$OPT_OMLX_MTP" || exit 1
    [ -z "$OPT_OMLX_TRUST" ] || qwen4_omlx_set_trust "$OPT_OMLX_TRUST" "$QWEN4_MODEL_PATH" || exit 1
  fi
  QWEN4I_ERROR=""
  qwen4i_draft
  qwen4i_key
  qwen4i_apps
  qwen4i_step "$(locopus_text 'Dock icon')"
  qwen4i_step "$(locopus_text 'Model startup')"
  qwen4i_finish_setup || qwen4_die "Could not activate the verified Locopus setup."
  qwen4i_complete_step
  qwen4_log '===== setup completed'
  qwen4i_event finished "" application "$QWEN4I_APPS_DIR/$LOCOPUS_NAME.app" engine "$QWEN4_ENGINE" model "$QWEN4_MODEL_PATH"
}

qwen4i_main "$@"
