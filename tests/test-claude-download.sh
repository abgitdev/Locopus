#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .work
fixture="$(mktemp -d "$PWD/.work/claude-download.XXXXXX")"
export QWEN4_TEST_ARCH=arm64 QWEN4_TEST_CHIP='Apple M4' QWEN4_TEST_MACOS=26.4 QWEN4_TEST_MEM_GB=32
export QWEN4_TEST_PATH="$fixture/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export QWEN4_BUILD_APPS="$fixture/build" QWEN4_TEST_SEARCH_ROOTS="$fixture/models"
mkdir -p "$fixture/"{bin,tmp,models}
export TMPDIR="$fixture/tmp"
printf GGUF > "$fixture/models/model.gguf"
for exe in brew llama-server; do
    printf '#!/bin/bash\n[ "$1" = --version ] && echo version:1.0\n' > "$fixture/bin/$exe"
done
cat > "$fixture/build" <<'BUILDER'
#!/bin/bash
[ "$1" = --dest ] && [ "$3" = --stage ] && [ "$2" = "$HOME/Applications" ] &&
    mkdir -p "$4/Locopus.app"
BUILDER
cat > "$fixture/bin/curl" <<'CURL'
#!/bin/bash
set -eu
target=""
for ((arg=1; arg<=$#; arg++)); do
    if [ "${!arg}" = --output ]; then next=$((arg + 1)); target="${!next}"; fi
done
[ "${!#}" = https://claude.ai/install.sh ]
body() {
    cat <<'INSTALLER'
#!/bin/bash
printf 'installer ran\n' > "$HOME/executed"
printf '#!/bin/bash\necho version:1.0\n' > "${QWEN4_TEST_PATH%%:*}/claude"
chmod +x "${QWEN4_TEST_PATH%%:*}/claude"
INSTALLER
}
if [ -z "$target" ]; then
    body
else
    body > "$target"
    if [ "$TEST_DOWNLOAD" = http-error ]; then printf '404\n'; else printf '200\n'; fi
fi
[ "$TEST_DOWNLOAD" != truncated ] || exit 18
CURL
chmod +x "$fixture/bin/"* "$fixture/build"
for scenario in truncated http-error complete; do
    export HOME="$fixture/$scenario" CFFIXED_USER_HOME="$fixture/$scenario"
    export QWEN4_HOME="$HOME/runtime" QWEN4_LOG_DIR="$HOME/logs" TEST_DOWNLOAD="$scenario"
    mkdir -p "$HOME"
    rc=0
    /bin/bash lib/install.sh --json --model "$fixture/models/model.gguf" --engine llama \
        --apps-dir "$HOME/Applications" > "$HOME/install.jsonl" 2> "$HOME/install.stderr" || rc=$?
    if [ "$scenario" = complete ]; then
        test "$rc" = 0
        grep -q '"state":"finished"' "$HOME/install.jsonl"
        test -s "$HOME/executed"
    else
        if [ -e "$HOME/executed" ]; then echo "FAIL: executed an incomplete or unsuccessful download" >&2; exit 1; fi
        test "$rc" != 0
        grep -q '"errorCode":"CLAUDE"' "$HOME/install.jsonl"
    fi
done
echo 'OK: only a complete Claude Code installer with HTTP 200 executes'
