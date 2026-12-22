#!/bin/bash
# Run core cases in an isolated test directory with stub model files.
# Only an already-running source server can exercise the optional idempotent start check.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# The same Mac in every run, whatever the real one is.
export QWEN4_TEST_ARCH=arm64 QWEN4_TEST_CHIP='Apple M4' QWEN4_TEST_MEM_GB=32
# Keep Russian expectations below as an explicit diagnostics locale check.
export LOCOPUS_LANGUAGE=ru
Q="$ROOT/bin/locopus"
T="$ROOT/.work/test-core"
rm -rf "$T"; mkdir -p "$T/runtime" "$T/logs" "$T/tmp"
export TMPDIR="$T/tmp"
. "$ROOT/tests/fake-draft.sh"
REAL_DRAFT="$T/fake-draft"; make_fake_draft "$REAL_DRAFT"
REAL_PORT="$(grep '^QWEN4_PORT=' "$ROOT/runtime/config.env" 2>/dev/null | cut -d'"' -f2)"; REAL_PORT="${REAL_PORT:-8000}"
mkdir -p "$T/fakemodel"
for i in 1 2 3; do printf 'GGUF' > "$T/fakemodel/Qwen4-35B-A3B-Q4_K_M-0000$i-of-00003.gguf"; done
REAL_MODEL="$T/fakemodel/Qwen4-35B-A3B-Q4_K_M-00001-of-00003.gguf"
fail=0
pass() { printf 'PASS  %s\n' "$1"; }
bad()  { printf 'FAIL  %s\n      %s\n' "$1" "$2"; fail=1; }

mkdir -p "$T/stubs"
cat > "$T/stubs/splash" <<'STUB'
#!/bin/bash
[ "${1:-}" = --version ] && { echo "Splash (stub)"; exit 0; }
[ "${1:-}" = serve ] && { echo "error: cannot prepare model: unsupported GGUF header (expected little-endian v3)" >&2; exit 1; }
exit 0
STUB
chmod +x "$T/stubs/splash"
export QWEN4_TEST_PATH="$T/stubs:/usr/bin:/bin:/usr/sbin:/sbin"

tq() { OUT="$(QWEN4_HOME="$T/runtime" QWEN4_LOG_DIR="$T/logs" QWEN4_STORE="$T/store" "$Q" "$@" 2>&1)"; RC=$?; }
cfg() { printf 'QWEN4_%s="%s"\n' "$1" "$2" >> "$T/runtime/config.env"; }

splash_count() { pgrep -f 'server.server .*--port '"$REAL_PORT" | wc -l | tr -d ' '; }

# Idempotent start when a server is already running.
if [ "$("$Q" status --machine | grep '^state=')" != "state=ready" ]; then
  printf 'SKIP  idempotent start and state=ready require a running server\n'
else
before="$(splash_count)"
o="$("$Q" start 2>&1)"; rc=$?
after="$(splash_count)"
if [ $rc -eq 0 ] && [ "$before" = "$after" ] && [ "$after" = 1 ]; then pass "idempotent start preserves the same server ($o)"
else bad "idempotent start" "rc=$rc before=$before after=$after out=$o"; fi
st="$("$Q" status --machine | grep '^state=')"
[ "$st" = "state=ready" ] && pass "status --machine: $st" || bad "status ready" "$st"
fi

# Offline model volume.
: > "$T/runtime/config.env"
cfg MODEL_PATH "/Volumes/Диск Которого Нет/Qwen4/Qwen4-35B-A3B-Q4_K_M-00001-of-00003.gguf"
cfg DRAFT_DIR "$REAL_DRAFT"
cfg PORT 8011
tq start
if [ $RC -eq 2 ] && printf '%s' "$OUT" | grep -q 'Подключите диск «Диск Которого Нет»'; then pass "disconnected volume returns 2 and explains the failure"
else bad "disconnected volume" "rc=$RC out=$OUT"; fi
tq status --machine
printf '%s' "$OUT" | grep -q '^model=nodisk' && pass "status --machine: model=nodisk" || bad "model=nodisk" "$OUT"

# Missing model file.
: > "$T/runtime/config.env"
cfg MODEL_PATH "$ROOT/.work/missing-model-00001-of-00002.gguf"; cfg DRAFT_DIR "$REAL_DRAFT"; cfg PORT 8011
tq start
[ $RC -eq 3 ] && printf '%s' "$OUT" | grep -q 'Файл модели не найден' && pass "missing model returns 3 and explains the failure" || bad "missing model" "rc=$RC out=$OUT"

# Incomplete split model.
mkdir -p "$T/model"; printf 'GGUF....' > "$T/model/m-00001-of-00002.gguf"
: > "$T/runtime/config.env"
cfg MODEL_PATH "$T/model/m-00001-of-00002.gguf"; cfg DRAFT_DIR "$REAL_DRAFT"; cfg PORT 8011
tq start
[ $RC -eq 5 ] && printf '%s' "$OUT" | grep -q 'Не хватает частей' && pass "missing shard returns 5 and explains the failure" || bad "missing shard" "rc=$RC out=$OUT"

# Missing draft model.
: > "$T/runtime/config.env"
cfg MODEL_PATH "$REAL_MODEL"; cfg DRAFT_DIR "$T/missing-draft"; cfg PORT 8011
tq start
[ $RC -eq 12 ] && printf '%s' "$OUT" | grep -q 'вспомогательной модели' && pass "missing draft returns 12 and explains the failure" || bad "missing draft" "rc=$RC out=$OUT"

# Port held by a separate loopback listener.
python3 -c 'import socket,time; s=socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(("127.0.0.1", 8019)); s.listen(1); time.sleep(60)' &
LISTENER=$!; sleep 1; REAL_PORT=8019
: > "$T/runtime/config.env"
cfg MODEL_PATH "$REAL_MODEL"; cfg DRAFT_DIR "$REAL_DRAFT"; cfg PORT "$REAL_PORT"
tq start
if [ $RC -eq 10 ] && printf '%s' "$OUT" | grep -q "Порт $REAL_PORT занят другой программой"; then pass "port conflict returns 10: $(printf '%s' "$OUT" | head -1)"
else bad "port conflict" "rc=$RC out=$OUT"; fi
tq status --machine
printf '%s' "$OUT" | grep -q '^state=foreign' && pass "status: state=foreign" || bad "state=foreign" "$OUT"
tq port auto
newport="$(QWEN4_HOME="$T/runtime" "$Q" port)"
[ $RC -eq 0 ] && [ "$newport" != "$REAL_PORT" ] && pass "port auto selects the free port $newport" || bad "port auto" "rc=$RC out=$OUT"
tq stop
printf '%s' "$OUT" | grep -q 'не запущена\|не наш сервер' && pass "stop is safe without a running server" || bad "stop without server" "$OUT"
kill $LISTENER 2>/dev/null

# The oMLX app's own server holds the port: a start moves to a free port.
# A copy of a system binary inside an app bundle is killed; a link keeps the bundle path.
mkdir -p "$T/oMLX.app/Contents/MacOS"; ln -s /bin/bash "$T/oMLX.app/Contents/MacOS/oMLX"
"$T/oMLX.app/Contents/MacOS/oMLX" -c 'python3 -c "import socket,sys,time; s=socket.socket(); s.bind((\"127.0.0.1\", 0)); s.listen(1); open(sys.argv[1], \"w\").write(str(s.getsockname()[1])); time.sleep(60)" "$0" & wait' "$T/omlx-app.port" &
OMLX_APP=$!
for _ in $(seq 50); do [ -s "$T/omlx-app.port" ] && break; sleep 0.1; done
APP_PORT="$(cat "$T/omlx-app.port")"
: > "$T/runtime/config.env"
cfg MODEL_PATH "$REAL_MODEL"; cfg DRAFT_DIR "$REAL_DRAFT"; cfg PORT "$APP_PORT"
tq status --machine
printf '%s' "$OUT" | grep -q '^state=stopped\|^state=failed' && pass "status: the oMLX app's server is not a port conflict" || bad "oMLX app state" "$OUT"
tq start
newport="$(QWEN4_HOME="$T/runtime" "$Q" port)"
if printf '%s' "$OUT" | grep -q "Порт $APP_PORT занят приложением oMLX" && [ "$newport" != "$APP_PORT" ]; then
  pass "start moves from the oMLX app's server to port $newport"
else bad "oMLX app port" "rc=$RC port=$newport out=$OUT"; fi
tq stop
pkill -P $OMLX_APP 2>/dev/null; kill $OMLX_APP 2>/dev/null

# Engine failure and retained diagnostic output.
printf 'GGUF fixture for engine failure' > "$T/model/broken.gguf"
: > "$T/runtime/config.env"
cfg MODEL_PATH "$T/model/broken.gguf"; cfg DRAFT_DIR "$REAL_DRAFT"; cfg PORT 8012; cfg START_TIMEOUT 120
tq start
tq wait
if [ $RC -eq 13 ] && printf '%s' "$OUT" | grep -q 'Последние строки лога'; then pass "Splash failure returns 13 with log details"
else bad "Splash failure" "rc=$RC out=$OUT"; fi
printf '%s\n' "$OUT" | sed 's/^/      | /' | head -8
tq status --machine
printf '%s' "$OUT" | grep -q '^state=failed' && pass "status: state=failed" || bad "state=failed" "$OUT"
if [ ! -e "$T/runtime/splash.pid" ] && [ ! -e "$T/runtime/splash.wrapper" ] && [ ! -e "$T/runtime/server.engine" ] &&
   [ ! -e "$T/runtime/server.model" ] && [ ! -e "$T/runtime/server.context" ] &&
   [ ! -e "$T/runtime/server.speculation" ] && [ -s "$T/runtime/splash.exit" ] &&
   [ "$(stat -f %Lp "$T/logs/server.log")" = 600 ]; then
  pass "engine exit clears runtime metadata and keeps the private diagnostic log"
else
  bad "runtime cleanup after engine exit" "$(ls "$T/runtime")"
fi

# The launch marker written by start must reset both metrics and failure diagnostics.
marker="$(grep '^=== Locopus: server started ' "$T/logs/server.log" | tail -n 1)"
if [ -n "$marker" ]; then
  {
    printf 'eval time = 2 ms / 4 tokens (2.0 tokens per second)\n'
    printf '%s\n' "$marker"
    printf 'eval time = 1 ms / 1 tokens (1.0 tokens per second)\n'
  } > "$T/logs/marker.log"
  metrics="$(QWEN4_SERVER_LOG="$T/logs/marker.log" /bin/bash -c '
    . "$1/lib/common.sh"; . "$1/lib/metrics.sh"; QWEN4_SERVER_LOG="$2"; locopus_metrics
  ' _ "$ROOT" "$T/logs/marker.log")"
  log_tail="$(/bin/bash -c '
    . "$1/lib/common.sh"; . "$1/lib/server.sh"; QWEN4_SERVER_LOG="$2"; qwen4_server_log_tail
  ' _ "$ROOT" "$T/logs/marker.log")"
  if printf '%s' "$metrics" | grep -q '"speed":1' && ! printf '%s' "$metrics" | grep -q '"output":4' &&
     ! printf '%s' "$log_tail" | grep -q '4 tokens'; then
    pass "server launch marker resets metrics and diagnostic history"
  else bad "server launch marker did not reset history" "$metrics"; fi
else bad "English server launch marker is missing" "$T/logs/server.log"; fi


/bin/bash -c 'exec -a llama-server /bin/sleep 30' & other=$!
printf '%s\n' "$other" > "$T/runtime/splash.pid"
tq stop
if [ "$RC" = 0 ] && kill -0 "$other" 2>/dev/null; then
  pass "stop leaves an unrelated process named like an engine running"
else
  bad "unrelated engine process" "$OUT"
fi
kill "$other" 2>/dev/null
wait "$other" 2>/dev/null
rm -f "$T/runtime/splash.pid"

# Model selection.
tq model "$T/model/broken.gguf.txt"
[ $RC -ne 0 ] && pass "model rejects a missing file" || bad "missing file" "$OUT"
printf 'NOTGGUF' > "$T/model/fake.gguf"
tq model "$T/model/fake.gguf"
[ $RC -ne 0 ] && printf '%s' "$OUT" | grep -q 'не GGUF' && pass "model rejects an invalid GGUF" || bad "invalid GGUF" "$OUT"
tq model "$(dirname "$REAL_MODEL")/$(basename "$REAL_MODEL" | sed 's/00001-of/00003-of/')"
[ $RC -eq 0 ] && grep -q -- '-00001-of-' "$T/runtime/config.env" && pass "selecting the third shard records the first" || bad "shard selection" "$OUT"

# A GGUF model beside a DFlash2 draft: the folder means the model, a folder with the draft alone is refused.
BESIDE="$T/Beside draft"
mkdir -p "$BESIDE"
printf '{"architectures": [\n "DFlash2DraftModel"\n ]}' > "$BESIDE/config.json"
printf 'draft' > "$BESIDE/model.safetensors"
tq model "$BESIDE"
[ "$RC" -ne 0 ] && pass "a folder with only a DFlash2 draft is not a model" || bad "draft folder" "$OUT"
printf 'GGUF' > "$BESIDE/Qwen4-35B-A3B-Q4_K_M.gguf"
tq model "$BESIDE"
if [ "$RC" -eq 0 ] && grep -qxF "QWEN4_MODEL_PATH=\"$BESIDE/Qwen4-35B-A3B-Q4_K_M.gguf\"" "$T/runtime/config.env"; then
  pass "a GGUF beside a DFlash2 draft is chosen by its folder"
else bad "GGUF beside a draft" "$OUT"; fi

MLX="$T/Qwen4-35B-A3B MLX"
mkdir -p "$MLX"
printf '{}' > "$MLX/config.json"
printf 'weights' > "$MLX/model-00002-of-00002.safetensors"
tq model "$MLX/"
if [ "$RC" -ne 0 ] && printf '%s\n' "$OUT" | grep -q 'model-00001-of-00002.safetensors'; then
  pass "model rejects an MLX folder with a missing first shard"
else bad "incomplete MLX folder" "$OUT"; fi
printf 'weights' > "$MLX/model-00001-of-00002.safetensors"
cfg ENGINE mtp
tq model "$MLX/"
if [ "$RC" -eq 0 ] && grep -qxF "QWEN4_MODEL_PATH=\"$MLX\"" "$T/runtime/config.env" && grep -qxF 'QWEN4_ENGINE="splash"' "$T/runtime/config.env"; then
  pass "selecting an MLX folder selects Splash"
else bad "MLX selection" "$OUT"; fi
tq engine mtp
[ "$RC" -ne 0 ] && printf '%s\n' "$OUT" | grep -q 'Для MLX выберите oMLX или Splash' && pass "MLX rejects llama.cpp + MTP" || bad "MLX with llama.cpp + MTP" "$OUT"
tq model "$REAL_MODEL"

# Run a shell function against the test configuration.
lib_call() {
  local code="$1"; shift
  QWEN4_HOME="$T/runtime" QWEN4_LOG_DIR="$T/logs" QWEN4_STORE="$T/store" bash -c \
    '. "$R/lib/common.sh"; . "$R/lib/draft.sh"; . "$R/lib/server.sh"; . "$R/lib/session.sh"; qwen4_load_config; '"$code" _ "$@"
}
export R="$ROOT"
# A model can disappear after preflight, while the server is still starting.
for missing_path in "/Volumes/Locopus-Missing-Volume/model.gguf" "$T/missing-during-start.gguf"; do
  if lib_call '
    QWEN4_MODEL_PATH="$1"
    qwen4_server_state() {
      if [ -e "$QWEN4_HOME/wait-visited" ]; then echo stopped
      else touch "$QWEN4_HOME/wait-visited"; echo starting; fi
    }
    rm -f "$QWEN4_HOME/wait-visited"
    rc=0; qwen4_check_model || rc=$?
    expected="$(qwen4_model_problem_text "$rc" | head -1)"
    [ -n "$expected" ] || exit 1
    out="$(qwen4_server_wait 2>&1)"
    printf "%s\n" "$out" | grep -qxF "⚠️  $expected"
  ' "$missing_path"; then
    pass "readiness reports a missing model or volume"
  else bad "readiness lost the model error" "$missing_path"; fi
done


# Only an installation record can authorize cleanup of an auxiliary file.
SD="$T/store-helpers"
draft="$SD/Qwen4-35B-A3B-DFlash2"
projector="$SD/mmproj-Qwen4-35B-A3B-F16.gguf"
: > "$T/runtime/config.env"
cfg DRAFT_DIR "$draft"; cfg MMPROJ_PATH "$projector"
cfg ADDED_FILES "$draft|$projector"
H="$(lib_call qwen4_owned_files)"
[ -z "$H" ] && pass "legacy paths alone never prove ownership" || bad "unowned auxiliary files" "$H"
lib_call 'qwen4_add_file_record "$1" first && qwen4_add_file_record "$2" second && qwen4_add_file_record "$1" latest' "$draft" "$projector"
H="$(lib_call qwen4_owned_files)"
[ "$H" = "$(printf 'latest|%s\nsecond|%s' "$draft" "$projector")" ] && pass "new fingerprints replace duplicate paths" || bad "auxiliary records" "$H"
cfg FILE_RECORDS "record $T/runtime/drafts/Qwen4-35B-A3B-DFlash2|record $SD/personal/mmproj-F16.gguf"
H="$(lib_call qwen4_owned_files)"
[ -z "$H" ] && pass "exclude alternate projectors and runtime folders" || bad "unexpected cleanup targets" "$H"

# Count registered Terminal sessions and stop only when idle.
: > "$T/runtime/config.env"
cfg MODEL_PATH "$REAL_MODEL"; cfg DRAFT_DIR "$REAL_DRAFT"; cfg PORT 8013
mkdir -p "$T/runtime/clients"
bash -c 'exec -a "locopus session" sleep 60' & WIN=$!
sleep 60 & NOTWIN=$!
: > "$T/runtime/clients/$WIN"; : > "$T/runtime/clients/$NOTWIN"
sleep 0.3
tq status --machine
printf '%s\n' "$OUT" | grep -qx 'windows=1' && pass "status --machine counts Terminal windows" || bad "windows=1" "$OUT"
tq stop-if-idle
printf '%s' "$OUT" | grep -q 'Открыто окон Claude: 1' && pass "stop-if-idle keeps the model running while a window is open" || bad "stop-if-idle with open window" "$OUT"
kill "$WIN" "$NOTWIN" 2>/dev/null; wait "$WIN" "$NOTWIN" 2>/dev/null
tq status --machine
printf '%s\n' "$OUT" | grep -qx 'windows=0' && pass "status --machine: windows=0" || bad "windows=0" "$OUT"
tq stop-if-idle
printf '%s' "$OUT" | grep -q 'Qwen4 выключена' && pass "stop-if-idle stops the model after windows close" || bad "stop-if-idle without windows" "$OUT"

# Context options and limits.
: > "$T/runtime/config.env"
cfg MODEL_PATH "$REAL_MODEL"; cfg DRAFT_DIR "$REAL_DRAFT"; cfg PORT 8014
tq context
[ $RC -eq 0 ] && [ "$OUT" = "120K" ] && pass "context defaults to 120K" || bad "context по умолчанию" "rc=$RC out=$OUT"
tq context 256K
[ $RC -eq 0 ] && grep -qxF 'QWEN4_MAX_CONTEXT="256K"' "$T/runtime/config.env" && pass "context 256K is stored in config.env" || bad "context 256K" "rc=$RC out=$OUT"
tq context
[ "$OUT" = "256K" ] && pass "context shows the stored value" || bad "context display" "$OUT"
tq context 1M
[ "$RC" -eq 0 ] && [[ "$OUT" == *1000000* ]] && grep -qxF 'QWEN4_MAX_CONTEXT="1M"' "$T/runtime/config.env" && pass "context 1M maps to 1,000,000 tokens" || bad "context 1M" "rc=$RC out=$OUT"
tq context 1024K
[ "$RC" -eq 0 ] && [[ "$OUT" == *1048576* ]] && pass "context 1024K maps to 1,048,576 tokens" || bad "context 1024K" "rc=$RC out=$OUT"
for context in 1048577 1025K 2M 999999999999999999999K; do
  tq context "$context"
  [ "$RC" -ne 0 ] && grep -qxF 'QWEN4_MAX_CONTEXT="1024K"' "$T/runtime/config.env" && pass "context rejects $context" || bad "context $context" "rc=$RC out=$OUT"
done
tq context abc
[ $RC -ne 0 ] && pass "context rejects nonnumeric input" || bad "context abc" "rc=$RC out=$OUT"

# The source configuration must survive the tests unchanged.
[ -f "$ROOT/runtime/config.env" ] && grep -q '^QWEN4_PORT="8011"' "$ROOT/runtime/config.env" && bad "configuration isolation" "test changed the live config.env" || pass "live runtime/config.env is unchanged"

# Retain a failing fixture for diagnosis.
[ "$fail" = 0 ] && rm -rf "$T"
exit $fail
