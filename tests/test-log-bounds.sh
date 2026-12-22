#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
mkdir -p "$root/.work"
sandbox="$(mktemp -d "$root/.work/log-bounds.XXXXXX")" || exit 1
[[ "$sandbox" == "$root/.work/log-bounds."?????? && -d "$sandbox" && ! -L "$sandbox" ]] || exit 1
readonly sandbox
trap 'rm -rf -- "$sandbox"' EXIT
export QWEN4_ROOT="$root" QWEN4_HOME="$sandbox" QWEN4_LOG_DIR="$sandbox/logs"
mkdir -p "$QWEN4_LOG_DIR"
. "$root/lib/common.sh"
locopus_prepare_log "$QWEN4_LAUNCHER_LOG"
/usr/bin/perl -e 'truncate $ARGV[0], 21 * 1024 * 1024 or die $!' "$QWEN4_LAUNCHER_LOG"
qwen4_log "rotation fixture"
if [ ! -f "$QWEN4_LAUNCHER_LOG.1" ]; then echo 'FAIL: launcher log was not rotated' >&2; exit 1; fi
grep -qF 'rotation fixture' "$QWEN4_LAUNCHER_LOG"
# Older versions could rotate an already oversized log.
server_previous="$QWEN4_SERVER_LOG.1"
/usr/bin/perl -e 'open my $old, ">", $ARGV[0] or die $!; truncate $old, 21 * 1024 * 1024 or die $!; seek $old, 0, 2 or die $!; print {$old} "last legacy line\n"' "$server_previous"
printf 'first current line\n' | locopus_write_log "$QWEN4_SERVER_LOG"
if [ "$(stat -f %z "$server_previous")" -ne 20971520 ]; then
    echo 'FAIL: the old server log exceeded the cap after the first append' >&2
    exit 1
fi
[ "$(tail -c 17 "$server_previous")" = 'last legacy line' ]
for file in "$QWEN4_INSTALL_LOG" "$QWEN4_SERVER_LOG" "$QWEN4_CLAUDE_UPDATE_LOG"; do
    /usr/bin/perl -e 'my $block = ("Line of output\n" x 4096); print $block for 1..660' |
        locopus_write_log "$file"
    test -s "$file.1"
    test ! -e "$file.2"
done
for file in "$QWEN4_LAUNCHER_LOG" "$QWEN4_INSTALL_LOG" "$QWEN4_SERVER_LOG" "$QWEN4_CLAUDE_UPDATE_LOG"; do
    for generation in "$file" "$file.1"; do
        [ "$(stat -f %z "$generation")" -le 20971520 ]
        [ "$(stat -f %Lp "$generation")" = 600 ]
    done
done
[ "$(stat -f %Lp "$QWEN4_LOG_DIR")" = 700 ]
printf 'untouched\n' > "$QWEN4_HOME/unrelated"
mv "$QWEN4_INSTALL_LOG.1" "$QWEN4_HOME/old-generation"
ln -s "$QWEN4_HOME/unrelated" "$QWEN4_INSTALL_LOG.1"
if printf 'unsafe write\n' | locopus_write_log "$QWEN4_INSTALL_LOG"; then exit 1; fi
grep -qx 'untouched' "$QWEN4_HOME/unrelated"
echo 'OK: all log streams retain one private generation with a 20 MiB limit'
