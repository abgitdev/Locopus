#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .work
fixture="$(mktemp -d "$PWD/.work/model-search.XXXXXX")"
export LOCOPUS_LANGUAGE=en
export HOME="$fixture/home" TMPDIR="$fixture/tmp" QWEN4_SEARCH_TIMEOUT=1
export QWEN4_TEST_PATH="$fixture/bin:/usr/bin:/bin:/usr/sbin:/sbin"
mkdir -p "$HOME" "$TMPDIR" "$fixture/"{bin,unavailable,slow,empty,found}
printf GGUF > "$fixture/found/Qwen4-35B-A3B.gguf"
cat > "$fixture/bin/find" <<'STUB'
#!/bin/bash
case "${2##*/}" in
    unavailable) echo 'Permission denied' >&2; exit 1 ;;
    slow) exec sleep 10 ;;
    *) exec /usr/bin/find "$@" ;;
esac
STUB
chmod +x "$fixture/bin/find"
probe() {
    local rc=0
    QWEN4_TEST_SEARCH_ROOTS="$2" /bin/bash lib/install.sh --models-json > "$fixture/result" 2> "$fixture/error" || rc=$?
    if [ "$rc" -ne "$1" ]; then echo "FAIL: model search returned $rc, expected $1" >&2; return 1; fi
}
probe 3 "$fixture/unavailable"
grep -qi 'could not read' "$fixture/error"
test ! -s "$fixture/result"
probe 4 "$fixture/slow"
grep -qi 'timed out' "$fixture/error"
test ! -s "$fixture/result"
probe 0 "$fixture/empty"
test ! -s "$fixture/error"
test ! -s "$fixture/result"
probe 5 "$fixture/unavailable:$fixture/found:$fixture/slow"
grep -qi 'could not read' "$fixture/error"
grep -qi 'timed out' "$fixture/error"
grep -q '"format":"gguf"' "$fixture/result"
/bin/bash lib/install.sh --check-model-json "$fixture/found/Qwen4-35B-A3B.gguf" > "$fixture/manual"
grep -q '"format":"gguf"' "$fixture/manual"
echo 'OK: unavailable, timed-out and empty model searches differ, with partial results and manual selection'
