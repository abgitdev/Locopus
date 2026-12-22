#!/bin/bash
set -euo pipefail
case "$PWD" in */app/native) ;; *) exit 2 ;; esac
sandbox_tests="$PWD/Tests/engines.sh"
auxiliary_tests="$PWD/Tests/auxiliary.sh"
root_tests="$(cd ../.. && pwd)/tests"
root="$(mktemp -d "$PWD/.build/native-test.XXXXXX")"
export LOCOPUS_LANGUAGE=ru
export HOME="$root/home" TMPDIR="$root/tmp" CFFIXED_USER_HOME="$root/home"
export QWEN4_TEST_PATH="$root/stubs:/usr/bin:/bin:/usr/sbin:/sbin" QWEN4_HOME="$root/runtime" QWEN4_LOG_DIR="$root/log"
export QWEN4_TEST_SEARCH_ROOTS="$root/models" QWEN4_STORE="$root/store" QWEN4_BUILD_APPS="$root/build-stub"
export QWEN4_TEST_ARCH=arm64 QWEN4_TEST_MEM_GB=32 QWEN4_TEST_CHIP="Apple M4" QWEN4_TEST_MACOS=26.4
mkdir -p "$HOME" "$TMPDIR" "$root/stubs" "$QWEN4_TEST_SEARCH_ROOTS" "$QWEN4_HOME"
cp -R ../../bin ../../lib "$root/"
mkdir -p "$root/app/native/Resources"
cp -R Resources/ru.lproj "$root/app/native/Resources/"
# Even a regression in the test must never install to /Applications.
mv "$root/lib/install.sh" "$root/lib/installer.sh"
cat > "$root/lib/install.sh" <<'STUB'
#!/bin/bash
if [ "$1" = --json ]; then set -- "$@" --apps-dir "$HOME/Applications"; fi
exec /bin/bash "$(dirname "$0")/installer.sh" "$@"
STUB
for name in splash llama-server claude brew; do
  cat > "$root/stubs/$name" <<'STUB'
#!/bin/bash
[ "$1" = --version ] || { touch "$HOME/unexpected"; exit 1; }
echo "version: 1.2.3"
STUB
done
cat > "$root/stubs/open" <<'OPEN'
#!/bin/bash
[ "$1" = -a ] && [ "$2" = Terminal ] && [ -x "$3" ] && [ ! -e "$HOME/fail-open" ] || exit 1
grep -q ' session ' "$3" || exit 1
echo "$3" >> "$HOME/terminal"
OPEN
cat > "$root/stubs/curl" <<'STUB'
#!/bin/bash
printf 000
exit 22
STUB
cat > "$root/build-stub" <<'STUB'
#!/bin/bash
[ "$2" = "$HOME/Applications" ] || exit 1
if [ -e "$HOME/delay" ]; then exec sleep 15; fi
[ ! -e "$HOME/fail" ] || exit 1
[ "$#" -eq 4 ] && [ "$3" = --stage ] && [ "${4%/*}" = "$2" ] || exit 1
mkdir -p "$4/Locopus.app"
STUB
chmod +x "$root/stubs/"* "$root/build-stub"
source ../../tests/fake-draft.sh
make_fake_draft "$QWEN4_STORE/Qwen4-35B-A3B-DFlash2"
cd "$QWEN4_TEST_SEARCH_ROOTS"
mkdir "Тест Qwen4-35B MLX"
printf '{}' > "Тест Qwen4-35B MLX/config.json"
/usr/bin/perl -e 'my $header = q({"mtp.fc.weight":{"dtype":"U8","shape":[1],"data_offsets":[0,1]}}); print pack("Q<", length $header), $header, "x"' > "Тест Qwen4-35B MLX/model.safetensors"
for n in 1 2; do printf GGUF > "Qwen4-35B-A3B-Q4_K_XL-0000$n-of-00002.gguf"; done
printf GGUF > mtp-1.gguf
printf GGUF > Qwen4-35B-Q4_K_M-00001-of-00003.gguf
printf bad > broken.gguf
cd "$root"
installer() { /bin/bash lib/install.sh "$@" 2>>"$root/stderr"; }
# A clean install must protect logs even with a permissive inherited umask.
umask 022
ln -s "$QWEN4_TEST_SEARCH_ROOTS" "$root/models-alias"
QWEN4_TEST_SEARCH_ROOTS="$QWEN4_TEST_SEARCH_ROOTS:$root/models-alias" installer --models-json > found.jsonl
[ "$(wc -l < found.jsonl)" -eq 2 ]
grep -q '"mtpKind":"mlx"' found.jsonl
[ ! -f "$QWEN4_HOME/config.env" ]
if installer --check-model-json models/broken.gguf; then exit 1; fi
if installer --json --model models/broken.gguf > failure; then exit 1; fi
grep -q '"errorCode":"MODEL"' failure
[ "$(stat -f %Lp "$QWEN4_LOG_DIR")" = 700 ]
[ "$(stat -f %Lp "$QWEN4_LOG_DIR/launcher.log")" = 600 ]
[ "$(stat -f %Lp "$QWEN4_LOG_DIR/install.log")" = 600 ]
if installer --json --model "models/Тест Qwen4-35B MLX" --engine mtp > failure; then exit 1; fi
grep -q '"errorCode":"MTP"' failure
mv stubs/brew brew.off
mv stubs/splash splash.off
if installer --json --model models/*XL-00002* > failure; then exit 1; fi
grep -q '"errorCode":"BREW"' failure
mv brew.off stubs/brew
mv splash.off stubs/splash
# Earlier Apple silicon can install GGUF with either llama.cpp mode.
QWEN4_TEST_CHIP="Apple M1 Pro" QWEN4_HOME="$root/m1-config" \
  installer --json --model models/*XL-00001* --engine llama > m1-events
grep -q '^QWEN4_ENGINE="llama"' "$root/m1-config/config.env"
grep -q '"state":"finished"' m1-events
grep '"phase":"splash"' m1-events | grep -q '"state":"skipped"'
QWEN4_TEST_CHIP="Apple M2 Ultra" QWEN4_HOME="$root/m2-config" \
  installer --json --model models/*XL-00001* --engine mtp > m2-events
grep -q '^QWEN4_ENGINE="mtp"' "$root/m2-config/config.env"
grep -q '"state":"finished"' m2-events
if QWEN4_TEST_CHIP="Apple M1 Pro" QWEN4_HOME="$root/m1-config" \
  installer --json --model models/*XL-00001* --engine splash > failure; then exit 1; fi
grep -q '"errorCode":"SPLASH_HARDWARE"' failure
if grep -q '"phase":"brew"' failure; then exit 1; fi
if QWEN4_TEST_CHIP="Apple M1 Pro" QWEN4_HOME="$root/m1-config" bin/locopus engine splash; then exit 1; fi
grep -q '^QWEN4_ENGINE="llama"' "$root/m1-config/config.env"
QWEN4_TEST_CHIP="Apple M1 Pro" QWEN4_HOME="$root/m1-config" bin/locopus status --json | grep -q '"splashSupported":false'
installer --json --model models/*XL-00002* --engine mtp > events
grep -q '^QWEN4_ENGINE="mtp"' "$QWEN4_HOME/config.env"
grep -q -- '-00001-of-00002.gguf"' "$QWEN4_HOME/config.env"
[ "$(grep -c '"state":"started"' events)" -eq 12 ]
grep -q '"state":"finished"' events
[ "$(grep -c '"disposition":"reused"' events)" -eq 2 ]
grep '"phase":"splash"' events | grep -q '"state":"skipped"'
grep '"phase":"llama"' events | grep -q '"state":"completed"'
# The real user may have a live service on 8000. Pick a free port in the fixture.
bin/locopus port auto >/dev/null
bin/locopus status --json > status.json
invalid_project="$root/"$'unsupported\npath'
mkdir "$invalid_project"
if bin/locopus open "$invalid_project" > invalid-project.txt 2>&1; then exit 1; fi
grep -q 'перенос строки' invalid-project.txt
[ ! -e "$HOME/terminal" ]
# Migrate existing logs without replacing their contents or following links.
chmod 755 "$QWEN4_LOG_DIR"
chmod +a 'everyone allow list,search' "$QWEN4_LOG_DIR"
for name in launcher.log server.log server.log.1 install.log update-claude.log; do
  printf 'existing entry\n' >> "$QWEN4_LOG_DIR/$name"
  chmod 644 "$QWEN4_LOG_DIR/$name"
  chmod +a 'everyone allow read' "$QWEN4_LOG_DIR/$name"
done
bin/locopus log -n 1 | grep -qx 'existing entry'
[ "$(stat -f %Lp "$QWEN4_LOG_DIR")" = 700 ]
for name in launcher.log server.log server.log.1 install.log update-claude.log; do
  [ "$(stat -f %Lp "$QWEN4_LOG_DIR/$name")" = 600 ]
  grep -qx 'existing entry' "$QWEN4_LOG_DIR/$name"
done
if ls -lde "$QWEN4_LOG_DIR" "$QWEN4_LOG_DIR/"*.log* | grep -q 'everyone allow'; then exit 1; fi
printf 'outside entry\n' > "$root/unrelated"
mv "$QWEN4_LOG_DIR/server.log" "$root/server.saved"
ln -s "$root/unrelated" "$QWEN4_LOG_DIR/server.log"
if bin/locopus log -n 1 >/dev/null 2>&1; then exit 1; fi
rm "$QWEN4_LOG_DIR/server.log"
ln "$root/unrelated" "$QWEN4_LOG_DIR/server.log"
if bin/locopus log -n 1 >/dev/null 2>&1; then exit 1; fi
[ "$(stat -f %Lp "$root/unrelated")" = 644 ]
grep -qx 'outside entry' "$root/unrelated"
rm "$QWEN4_LOG_DIR/server.log"
mv "$root/server.saved" "$QWEN4_LOG_DIR/server.log"
(
  mkdir "$root/claude-update"
  cat > "$root/claude-update/claude" <<'SH'
#!/bin/bash
case "$1" in --version) echo '1.2.3' ;; update) echo 'external update output' >&2 ;; *) exit 2 ;; esac
SH
  chmod 700 "$root/claude-update/claude"
  update_logs="$root/claude-update/logs"
  QWEN4_LOG_DIR="$update_logs" QWEN4_TEST_PATH="$root/claude-update:$QWEN4_TEST_PATH" bin/locopus update-claude >/dev/null
  [ "$(stat -f %Lp "$update_logs/update-claude.log")" = 600 ]
  grep -qx 'external update output' "$update_logs/update-claude.log"
)
echo 'OK: private log creation and migration, including ACLs, rotated logs and linked paths'
# Keep windows with launch overrides plus an older client file with no mode.
(
  mkdir -p "$QWEN4_HOME/clients"
  /bin/bash -c 'exec -a "locopus session" /bin/sleep 15' & current=$!
  /bin/bash -c 'exec -a "locopus session" /bin/sleep 15' & automatic=$!
  /bin/bash -c 'exec -a "qwen4 session" /bin/sleep 15' & legacy=$!
  trap '
    kill "$current" "$automatic" "$legacy" 2>/dev/null || :
    wait "$current" "$automatic" "$legacy" 2>/dev/null || :
    rm -f "$QWEN4_HOME/clients/$current" "$QWEN4_HOME/clients/$automatic" "$QWEN4_HOME/clients/$legacy"
  ' EXIT
  printf '%s\n' "$root" bypassPermissions > "$QWEN4_HOME/clients/$current"
  printf '%s\n' "$root" auto > "$QWEN4_HOME/clients/$automatic"
  printf '%s\n' "$root" > "$QWEN4_HOME/clients/$legacy"
  bin/locopus status --json > session-status.json
)
key="$(sed -n 's/^QWEN4_API_KEY="\(.*\)"$/\1/p' "$QWEN4_HOME/config.env")"
[ -n "$key" ] && ! grep -qF "$key" events status.json || exit 1
"$1" "$root"
# A separate oMLX profile uses the selected MLX checkpoint and explicit code consent.
(
  export QWEN4_HOME="$root/omlx-data" QWEN4_TEST_PATH="$root/omlx-stubs:$QWEN4_TEST_PATH"
  mkdir -p "$root/omlx-stubs"
  cat > "$root/omlx-stubs/omlx" <<'STUB'
#!/bin/bash
case "$*" in --version) echo 0.8.6rc2 ;; "serve --help") echo --headless ;; *) exit 2 ;; esac
STUB
  chmod +x "$root/omlx-stubs/omlx"
  model="$root/Qwen4-35B MLX"
  cp -R "$root/models/Тест Qwen4-35B MLX" "$model"
  printf '{"auto_map":{"AutoTokenizer":["tokenization_qwen4.Qwen4Tokenizer",null]}}' > "$model/tokenizer_config.json"
  touch "$model/tokenization_qwen4.py"
  installer --json --model "$model" --engine omlx --omlx-mtp 8 --omlx-trust off > omlx-events
  grep -q '"phase":"omlx"' omlx-events
  bin/locopus status --json > omlx-status
  for field in '"engine":"omlx"' '"omlxMTP":"8"' '"omlxAvailable":true' '"omlxTrusted":false' '"omlxNeedsCode":true'; do
    grep -q "$field" omlx-status
  done
  [ "$(bin/locopus omlx-concurrent)" = 1 ]
  bin/locopus omlx-concurrent 2
  [ "$(bin/locopus omlx-concurrent)" = 2 ]
  bin/locopus omlx-concurrent 1
  for invalid in 0 9 10 02 -1 1.5 other; do
    if bin/locopus omlx-concurrent "$invalid" >/dev/null 2>&1; then exit 1; fi
    [ "$(bin/locopus omlx-concurrent)" = 1 ]
    if bin/locopus omlx-mtp "$invalid" >/dev/null 2>&1; then exit 1; fi
    if installer --json --model "$model" --engine omlx --omlx-mtp "$invalid" > bad-depth; then exit 1; fi
    [ "$(bin/locopus omlx-mtp)" = 8 ]
  done
  if bin/locopus start > rejected 2>&1; then exit 1; fi
  grep -q 'Python' rejected
  bin/locopus omlx-trust on "$model"
  bin/locopus status --json > omlx-status
  grep -q '"omlxTrusted":true' omlx-status
  (
    export QWEN4_ROOT="$root"
    . lib/common.sh
    . lib/draft.sh
    . lib/server.sh
    for mode in 1 2 3 4 5 6 7 8 auto off; do
      bin/locopus omlx-mtp "$mode"
      qwen4_load_config
      [ "$(qwen4_omlx_mode)" = "$mode" ]
      [ "$(qwen4_omlx_speculation)" = "lightning-$mode,trusted,jobs1,ram${QWEN4_MEMORY_LIMIT_GB:-auto}" ]
      qwen4_omlx_prepare "$QWEN4_HOME/profile" "$(qwen4_omlx_mode)"
      /usr/bin/perl -MJSON::PP -0777 -e '
        my ($m) = values %{decode_json(scalar <STDIN>)->{models}};
        die unless $m->{trust_remote_code} && !$m->{dflash_enabled};
        die unless !!$m->{mtp_enabled} == ($ARGV[0] ne "off");
        die unless ($m->{mtp_fixed_depth} // "") eq ($ARGV[0] =~ /^[1-8]$/ ? $ARGV[0] : "");
      ' "$mode" < "$QWEN4_HOME/profile/model_settings.json"
    done
  )
  # Each model keeps its own permission; taking one back leaves the other.
  other="$root/Qwen4-35B second"
  cp -R "$model" "$other"
  trusted() { bin/locopus status --json | grep -q "\"omlxTrusted\":$1"; }
  bin/locopus select-model "$other" > /dev/null
  trusted false
  if bin/locopus omlx-trust on "$model"; then exit 1; fi
  bin/locopus omlx-trust on "$other"
  bin/locopus omlx-trust on "$other"
  trusted true
  [ "$(sed -n 's/^QWEN4_OMLX_TRUST="\(.*\)"$/\1/p' "$QWEN4_HOME/config.env" | wc -w)" -eq 2 ]
  bin/locopus select-model "$model" > /dev/null
  trusted true
  bin/locopus omlx-trust off "$model"
  trusted false
  bin/locopus select-model "$other" > /dev/null
  trusted true
  bin/locopus omlx-trust off "$other"
  grep -qxF 'QWEN4_OMLX_TRUST=""' "$QWEN4_HOME/config.env"
  rm -rf "$other"
  bin/locopus select-model "$model" > /dev/null
  bin/locopus omlx-trust on "$model"
  echo '# revised' >> "$model/tokenization_qwen4.py"
  bin/locopus status --json > omlx-status
  grep -q '"omlxTrusted":false' omlx-status
  bin/locopus omlx-trust off "$model"
  echo 'OK: isolated oMLX setup, Lightning Auto/1–8/off and model code consent'
)
# Reproduce a tiktoken-only Qwen4 with DFlash2 already present and an empty Hub cache.
(
  export QWEN4_HOME="$root/compat-data"
  model="$root/Qwen4-35B-A3B-oQ3h-mtp"
  cp -R "$root/models/Тест Qwen4-35B MLX" "$model"
  printf '{"model_type":"qwen4_moe"}' > "$model/config.json"
  printf 'fixture' > "$model/tiktoken.model"
  if installer --json --model "$model" --engine splash > compat-events; then exit 1; fi
  grep -q '"errorCode":"TOKENIZER"' compat-events
  test ! -f "$QWEN4_HOME/config.env"
  test ! -f "$model/tokenizer.json"
  mkdir "$model/tokenizer-compat"
  printf '{}' > "$model/tokenizer-compat/tokenizer.json"
  installer --json --model "$model" --engine splash > compat-events
  mv "$model/tokenizer-compat" "$root/compat-saved"
  bin/locopus status --json > compat-status
  grep -q '"splashTokenizerMissing":true' compat-status
  if bin/locopus start > compat-error 2>&1; then exit 1; fi
  grep -q 'токенизатор' compat-error
  test ! -f "$QWEN4_HOME/splash.pid"
  echo 'OK: missing Splash tokenizer is distinct from DFlash2, native tokenizer bypasses download'
)
# A clean installation asks Homebrew for only the selected engine.
(
  mv stubs/brew brew.original
  mv stubs/splash splash.original
  mv stubs/llama-server llama-server.original
  cat > stubs/brew <<'BREW'
#!/bin/bash
[ "$1" != --version ] || { echo 'Homebrew fixture'; exit 0; }
[ "$#" = 2 ] && [ "$1" = install ] || exit 1
printf '%s\n' "$2" >> "$HOME/brew-install"
case "$2" in
  incoai/tap/splash) cp splash.original stubs/splash ;;
  llama.cpp) cp llama-server.original stubs/llama-server ;;
  *) exit 1 ;;
esac
BREW
  chmod +x stubs/brew
  QWEN4_HOME="$root/clean-splash" installer --json --model models/*XL-00001* --engine splash > clean-splash.jsonl
  [ "$(cat "$HOME/brew-install")" = "incoai/tap/splash" ] && [ ! -e stubs/llama-server ]
  grep '"phase":"llama"' clean-splash.jsonl | grep -q '"state":"skipped"'
  rm stubs/splash "$HOME/brew-install"
  QWEN4_HOME="$root/clean-llama" installer --json --model models/*XL-00001* --engine llama > clean-llama.jsonl
  [ "$(cat "$HOME/brew-install")" = "llama.cpp" ] && [ ! -e stubs/splash ]
  grep '"phase":"splash"' clean-llama.jsonl | grep -q '"state":"skipped"'
  grep '"phase":"draft"' clean-llama.jsonl | grep -q '"state":"skipped"'
  rm stubs/brew
  QWEN4_HOME="$root/llama-no-brew" installer --json --model models/*XL-00001* --engine mtp > llama-no-brew.jsonl
  grep '"phase":"brew"' llama-no-brew.jsonl | grep -q '"state":"skipped"'
  mv brew.original stubs/brew
  mv splash.original stubs/splash
  mv llama-server.original stubs/llama-server
  echo 'OK: clean install of Splash and llama.cpp pulls only the selected engine'
)
# Run the generated Terminal script against a simulated ready server and a fake CLI.
# This copy cannot launch the actual engine or the user's Claude executable.
(
  touch .locopus-bundle
  mv stubs/claude stubs/claude.original
  cat > stubs/claude <<'CLI'
#!/bin/bash
if [ "$1" = --help ]; then echo '--permission-mode "manual"'; exit 0; fi
pwd > "$HOME/launched-folder"
printf '%s\n' "${NO_COLOR-unset}" > "$HOME/color"
printf '%s\n' "$@" > "$HOME/argv"
printf '%s\n' "$CLAUDE_CODE_MAX_CONTEXT_TOKENS" "${CLAUDE_CODE_AUTO_COMPACT_WINDOW-unset}" "$ANTHROPIC_BASE_URL" > "$HOME/endpoint"
printf '%s\n' "${CLAUDE_CODE_MAX_OUTPUT_TOKENS-unset}" "${CLAUDE_CODE_DISABLE_WEB_FETCH-unset}" "${CLAUDE_CODE_OAUTH_TOKEN-unset}" "${ANTHROPIC_API_KEY-unset}" "$CLAUDE_CODE_USE_VERTEX" > "$HOME/client-options"
CLI
  chmod +x stubs/claude
  cp lib/server.sh server.orig
  cat >> lib/server.sh <<'STUB'
qwen4_server_start() { return 0; }
qwen4_server_state() { echo ready; }
qwen4_server_wait() { return 0; }
STUB
  legacy="$QWEN4_HOME/claude-config/settings.json"
  mkdir -p "$(dirname "$legacy")"
  cat > "$legacy" <<'JSON'
{
  "permissions": {
    "deny": ["WebSearch"]
  },
  "autoUpdates": false
}
JSON
  # Open a fresh launch file after the restart checks removed the first one.
  bin/locopus open-session "$root/models/Тест Qwen4-35B MLX" 1M acceptEdits reuse
  CLAUDE_CODE_MAX_OUTPUT_TOKENS=1234 CLAUDE_CODE_OAUTH_TOKEN=mock-oauth ANTHROPIC_API_KEY=mock-api \
    CLAUDE_CODE_USE_VERTEX=1 NO_COLOR=1 TERM=xterm-256color TERM_PROGRAM=Apple_Terminal \
    /usr/bin/script -q /dev/null /bin/bash "$(tail -1 "$HOME/terminal")" </dev/null > "$HOME/first"
  grep -qxF unset "$HOME/color"
  grep -qxF '{}' "$legacy"
  if grep -qxF -- '--disallowedTools' "$HOME/argv"; then exit 1; fi
  printf '1234\nunset\nunset\nunset\n0\n' | cmp - "$HOME/client-options"
  printf '%s\n' '{"permissions":{"deny":["Bash"]},"autoCompactWindow":200000}' > "$legacy"
  cp "$legacy" "$HOME/user-settings"
  [ "$(grep -c '^--permission-mode$' "$HOME/argv")" = 1 ]
  grep -q 'контекст: 1M · разрешения: правки без вопросов' "$HOME/first"
  grep -Fxq "$root/models/Тест Qwen4-35B MLX" "$HOME/launched-folder"
  grep -qx acceptEdits "$HOME/argv"
  grep -qxF 1000000 "$HOME/endpoint"
  grep -qxF unset "$HOME/endpoint"
  grep -q '^http://127.0.0.1:' "$HOME/endpoint"
  mv stubs/curl stubs/curl.original
  cat > stubs/curl <<'CURL'
#!/bin/bash
case "${!#}" in
  */v1/models) printf '%s\n' '{"data":[{"id":"other/model","context_length":12345},{"id":"local/qwen4","context_length":49152}]}' ;;
  */props) printf '%s\n' '{"default_generation_settings":{"n_ctx":32768}}' ;;
  *) printf 000; exit 22 ;;
esac
CURL
  chmod +x stubs/curl
  printf 64K > "$QWEN4_HOME/server.context"
  printf splash > "$QWEN4_HOME/server.engine"
  bin/locopus open-session "$root" 64K default reuse
  CLAUDE_CODE_AUTO_COMPACT_WINDOW=230000 /bin/bash "$(tail -1 "$HOME/terminal")" </dev/null > "$HOME/lower"
  [ "$(sed -n '1p' "$HOME/endpoint")" = 49152 ]
  [ "$(sed -n '2p' "$HOME/endpoint")" = 230000 ]
  cmp "$legacy" "$HOME/user-settings"
  grep -q 'контекст: 49152' "$HOME/lower"
  printf mtp > "$QWEN4_HOME/server.engine"
  NO_COLOR=1 bin/locopus run -p test
  grep -qxF 1 "$HOME/color"
  [ "$(sed -n '1p' "$HOME/endpoint")" = 32768 ]
  [ "$(sed -n '2p' "$HOME/endpoint")" = unset ]
  rm "$QWEN4_HOME/server.context" "$QWEN4_HOME/server.engine"
  mv stubs/curl.original stubs/curl
  for mode in inherit default auto plan bypassPermissions; do
    bin/locopus open-session "$root" 64K "$mode" reuse
    /bin/bash "$(tail -1 "$HOME/terminal")" </dev/null > "$HOME/next"
    case "$mode" in
      inherit) if grep -qxF -- '--permission-mode' "$HOME/argv"; then exit 1; fi ;;
      default) grep -qxF manual "$HOME/argv" ;;
      *) grep -qxF "$mode" "$HOME/argv" ;;
    esac
    # Auto mode runs only when it was chosen.
    if [ "$mode" = auto ]; then
      if grep -q disableAutoMode "$HOME/argv"; then exit 1; fi
    else grep -qxF '{"disableAutoMode":"disable"}' "$HOME/argv"; fi
  done
  for value in '{"permissions":{"defaultMode":"auto"}}' '{"permissions":{"defaultMode":"plan"}}' 'broken'; do
    printf '%s\n' "$value" > "$legacy"
    bin/locopus open-session "$root" 64K inherit reuse
    /bin/bash "$(tail -1 "$HOME/terminal")" </dev/null > "$HOME/next"
    case "$value" in
      *auto*) if grep -q disableAutoMode "$HOME/argv"; then exit 1; fi ;;
      *) grep -qxF '{"disableAutoMode":"disable"}' "$HOME/argv" ;;
    esac
    grep -qxF -- "$value" "$legacy"
  done
  mv server.orig lib/server.sh
  mv stubs/claude.original stubs/claude
  rm .locopus-bundle
  echo 'OK: local routing, effective context, optional compaction, native policy and all permission choices'
)
# Closing a Terminal with a ready server leaves shutdown to the idle timer.
(
  QWEN4_ROOT="$root"
  . lib/common.sh; . lib/draft.sh; . lib/server.sh; . lib/session.sh
  qwen4_load_config
  qwen4_server_start() { return 0; }
  qwen4_server_state() { echo ready; }
  qwen4_server_wait() { return 0; }
  qwen4_server_pid() { echo 99; }
  qwen4_server_clients() { echo 0; }
  qwen4_server_stop() { touch "$root/stopped-on-exit"; }
  qwen4_run_claude() { return 0; }
  (/bin/bash -c 'exit 0'; qwen4_session "$root" >/dev/null)
)
[ ! -e "$root/stopped-on-exit" ]
echo 'OK: closing a session leaves the ready server running'
(
  QWEN4_ROOT="$root"
  . lib/common.sh; . lib/draft.sh; . lib/server.sh; . lib/desktop.sh
  qwen4_engine_json() {
    case "$1" in
      /status) printf '%s\n' '{"capabilities":{"max_context_tokens":122880},"vision":false,"metrics":{"drafted_tokens":82,"accepted_draft_tokens":36},"internal":"not for the desktop"}' ;;
      /props) printf '%s\n' '{"default_generation_settings":{"n_ctx":65536},"modalities":{"vision":true}}' ;;
      *) return 1 ;;
    esac
  }
  splash_fields="$(locopus_live_engine_fields splash)"
  printf '%s\n' "$splash_fields" | grep -q '"dflashGenerated":82'
  printf '%s\n' "$splash_fields" | grep -q '"dflashAccepted":36'
  printf '%s\n' "$splash_fields" | grep -q '"effectiveContext":122880'
  printf '%s\n' "$splash_fields" | grep -q '"runningVision":false'
  if printf '%s\n' "$splash_fields" | grep -q 'not for the desktop'; then exit 1; fi
  llama_fields="$(locopus_live_engine_fields mtp)"
  printf '%s\n' "$llama_fields" | grep -q '"effectiveContext":65536'
  printf '%s\n' "$llama_fields" | grep -q '"runningVision":true'
  if printf '%s\n' "$llama_fields" | grep -q 'dflash'; then exit 1; fi
)
echo 'OK: running image capability and engine-specific DFlash counters'
# Split GGUF with an embedded NextN head and no extra draft weights.
gg="$root/GGUF model"
mkdir -p "$gg"
first="$gg/Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf"
second="$gg/Qwen4-35B-A3B-UD-Q4_K_M-00002-of-00002.gguf"
/usr/bin/perl -e '
  my $tokenizer = "tokenizer.ggml.tokens";
  my $head = "qwen4exp.nextn_predict_layers";
  print "GGUF", pack("VQ<Q<",3,0,2);
  print pack("Q<", length $tokenizer),$tokenizer,pack("VVQ<",9,8,18000);
  my $token = pack("Q<",32) . ("x" x 32);
  print $token x 18000;
  print pack("Q<",length $head),$head,pack("VV",4,1);
' > "$first"
printf GGUF > "$gg/mmproj-BF16.gguf"
if installer --check-model-json "$gg" > probe; then exit 1; fi
/usr/bin/perl -e 'print "GGUF", pack("VQ<Q<",3,0,0)' > "$second"
installer --check-model-json "$gg" > probe
grep -q '"mtpKind":"none"' probe
/usr/bin/perl -e '
  my $name = "blk.40.nextn.eh_proj.weight";
  print "GGUF", pack("VQ<Q<Q<",3,1,0,length $name), $name, pack("VQ<VQ<",1,1,0,0);
' > "$second"
installer --check-model-json "$gg" > probe
grep -q '"mtp":true' probe
grep -q '00001-of-00002.gguf' probe
bin/locopus select-model "$gg" >/dev/null
grep -qx 'QWEN4_ENGINE="splash"' "$QWEN4_HOME/config.env"
bin/locopus select-mtp "$gg" >/dev/null
grep -qx 'QWEN4_ENGINE="mtp"' "$QWEN4_HOME/config.env"
bin/locopus status --json > probe
grep -q '"mtpKind":"embedded"' probe
grep -q '"vision":true' probe
test_args() (
  set +eu
  QWEN4_ROOT="$root"
  . lib/common.sh; . lib/draft.sh; . lib/server.sh
  qwen4_load_config
  qwen4_preflight || exit 1
  QWEN4_MAX_CONTEXT=1M
  qwen4_llama_args || :
  qwen4_serve_args || :
)
test_args > args
[ "$(grep -cx '1000000' args)" -eq 2 ]
grep -qx 'draft-mtp' args
grep -qxF "$gg/mmproj-BF16.gguf" args
mv "$gg/mmproj-BF16.gguf" "$root/mmproj-BF16.gguf"
bin/locopus status --json > probe
grep -q '"vision":false' probe
if bin/locopus select-projector "$root/mmproj-BF16.gguf" "$second"; then exit 1; fi
# A model picked as a projector has its own answer, other files do not.
code=0; bin/locopus select-projector "$second" "$first" || code=$?; [ "$code" = 3 ]
code=0; bin/locopus select-projector "$root/args" "$first" || code=$?; [ "$code" = 1 ]
bin/locopus select-projector "$root/mmproj-BF16.gguf" "$first"
bin/locopus status --json > probe
grep -q '"vision":true' probe
test_args > args
grep -qxF "$root/mmproj-BF16.gguf" args
mv "$root/mmproj-BF16.gguf" "$gg/mmproj-BF16.gguf"
test_args > args
grep -qxF "$gg/mmproj-BF16.gguf" args
if grep -qx -- '-md' args; then exit 1; fi
printf GGUF > "$gg/other.gguf"
cp "$QWEN4_HOME/config.env" original.env
if bin/locopus select-mtp "$gg/other.gguf" >/dev/null 2>&1; then exit 1; fi
cmp "$QWEN4_HOME/config.env" original.env
if installer --check-model-json "$gg" > probe; then exit 1; fi
bin/locopus model "$gg/other.gguf" >/dev/null
test_args > args
if grep -qx -- 'draft-mtp' args; then exit 1; fi
if bin/locopus engine mtp > probe 2>&1; then exit 1; fi
printf GGUF > "$gg/mtp-Q8_0.gguf"
bin/locopus engine mtp >/dev/null
test_args > args
grep -qx -- '-md' args
grep -qxF "$gg/mtp-Q8_0.gguf" args
echo 'OK: split GGUF folder, missing and ambiguous parts, embedded and external MTP, plain llama.cpp'
if /bin/bash lib/remove-native.sh --json --yes > refusal; then exit 1; fi
grep -q '"errorCode":"BUNDLE"' refusal
if installer --model "$gg" > refusal; then exit 1; fi
[ ! -s refusal ]
grep -qF "$key" "$QWEN4_HOME/config.env"
[ ! -e "$HOME/unexpected" ]

/bin/bash "$sandbox_tests" "$root"
/bin/bash "$root_tests/test-reconfigure.sh"
/usr/bin/python3 -B "$root_tests/test-lifecycle.py"
(cd "$(dirname "$auxiliary_tests")/.." && /bin/bash "$auxiliary_tests" "$root")
# Exercise the actual packaged installer on a read-only volume, with the same stubs.
if [ -n "${2:-}" ]; then
  tools="$2/Contents/Resources/Tools"
  [ -f "$tools/.locopus-bundle" ] && [ "$HOME" = "$root/home" ] || exit 1
  unset QWEN4_BUILD_APPS QWEN4_HOME QWEN4_LOG_DIR
  app="$HOME/Applications/Locopus.app"
  if [ -e "$app" ]; then mv "$app" "$root/builder-stub.app"; fi
  data="$HOME/Library/Application Support/Locopus"
  /bin/bash "$tools/lib/install.sh" --json --model "$QWEN4_TEST_SEARCH_ROOTS/Тест Qwen4-35B MLX" \
    --engine splash --apps-dir "$HOME/Applications" > portable.jsonl 2> portable.stderr
  grep -q '"state":"finished"' portable.jsonl
  [ -f "$data/installation.complete" ] && [ -s "$data/config.env" ] || exit 1
  codesign --verify --deep --strict "$app"
  diff -qr "$2" "$app"
  "$app/Contents/Resources/Tools/bin/locopus" status --json > portable-status.json
  [ -x "$tools/bin/qwen4" ]
  if "$tools/bin/qwen4" --help >/dev/null; then exit 1; fi
  [ "$(stat -f %Lp "$HOME/Library/Logs/Locopus")" = 700 ]
  [ "$(stat -f %Lp "$HOME/Library/Logs/Locopus/launcher.log")" = 600 ]
  [ "$(stat -f %Lp "$HOME/Library/Logs/Locopus/install.log")" = 600 ]
  grep -q 'Тест Qwen4-35B MLX' portable-status.json
  [ ! -e "$HOME/unexpected" ]
  echo 'Packaged installation and CLI status passed'
  # Replace only the fixture's helper. Never run the actual trash action.
  cp "$(dirname "$1")/MockCleanup" "$app/Contents/MacOS/Cleanup"
  cmp "$(dirname "$1")/MockCleanup" "$app/Contents/MacOS/Cleanup"
  mkdir -p "$HOME/MockTrash" "$HOME/Library/Preferences" "$HOME/Library/Caches/local.locopus.desktop" "$HOME/SystemCache/local.locopus.installer"
  touch "$HOME/Library/Preferences/local.locopus.desktop.plist" "$HOME/Library/Preferences/local.locopus.unrelated.plist"
  mkdir -p "$data/claude-config/projects/example" "$HOME/.claude/projects/example" "$HOME/ExampleProject/.claude"
  printf 'Locopus history\n' > "$data/claude-config/history.jsonl"
  printf 'Locopus transcript\n' > "$data/claude-config/projects/example/session.jsonl"
  printf 'Personal history\n' > "$HOME/.claude/projects/example/session.jsonl"
  printf '{}\n' > "$HOME/.claude.json"
  printf '{}\n' > "$HOME/ExampleProject/.claude/settings.json"
  uninstall="$app/Contents/Resources/Tools/lib/remove-native.sh"
  if /bin/bash "$uninstall" --json > remove.log; then exit 1; fi
  grep -q '"errorCode":"CONFIRM"' remove.log
  mkdir -p "$data/clients"
  bash -c 'exec -a "locopus session" sleep 60' & client=$!
  sleep 0.3; touch "$data/clients/$client"
  if /bin/bash "$uninstall" --json --yes > remove.log; then exit 1; fi
  grep -q '"errorCode":"ACTIVE"' remove.log
  kill "$client"; wait "$client" 2>/dev/null || :; mv "$data/clients/$client" "$HOME/test-client"
  touch "$HOME/MockTrash/1"
  if /bin/bash "$uninstall" --json --yes > remove.log; then exit 1; fi
  grep -q '"errorCode":"TRASH"' remove.log
  test -s "$data/config.env"
  test -d "$HOME/Library/Logs/Locopus"
  test ! -e "$HOME/MockTrash/0"
  mv "$HOME/MockTrash/1" "$HOME/collision"
  /bin/bash "$uninstall" --json --yes > remove.log
  grep -q '"state":"finished"' remove.log
  test ! -e "$app"
  test ! -e "$data"
  test -f "$HOME/MockTrash/1/config.env"
  test -s "$HOME/MockTrash/1/claude-config/.claude.json"
  grep -qxF 'Locopus history' "$HOME/MockTrash/1/claude-config/history.jsonl"
  grep -qxF 'Locopus transcript' "$HOME/MockTrash/1/claude-config/projects/example/session.jsonl"
  test -d "$HOME/MockTrash/2/Contents"
  test ! -e "$HOME/Library/Preferences/local.locopus.desktop.plist"
  test ! -e "$HOME/Library/Caches/local.locopus.desktop"
  test ! -e "$HOME/SystemCache/local.locopus.installer"
  test -f "$HOME/Library/Preferences/local.locopus.unrelated.plist"
  grep -qxF 'Personal history' "$HOME/.claude/projects/example/session.jsonl"
  test -s "$HOME/.claude.json"
  test -s "$HOME/ExampleProject/.claude/settings.json"
  test -s "$QWEN4_TEST_SEARCH_ROOTS/Тест Qwen4-35B MLX/model.safetensors"
  test -d "$QWEN4_STORE/Qwen4-35B-A3B-DFlash2"
  echo 'OK: isolated uninstall moves the Locopus profile and chats, preserves personal chats and projects, and rolls back on failure'
fi
