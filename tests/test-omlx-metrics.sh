#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
mkdir -p "$root/.work"
sandbox="$(mktemp -d "$root/.work/omlx-metrics.XXXXXX")" || exit 1
[[ "$sandbox" == "$root/.work/omlx-metrics."?????? && -d "$sandbox" && ! -L "$sandbox" ]] || exit 1
readonly sandbox
trap 'rm -rf -- "$sandbox"' EXIT
export QWEN4_ROOT="$root" QWEN4_HOME="$sandbox" QWEN4_LOG_DIR="$sandbox/logs"
mkdir -p "$QWEN4_LOG_DIR"
. "$root/lib/common.sh"
. "$root/lib/metrics.sh"
log="$QWEN4_SERVER_LOG"
check() {
  locopus_metrics | /usr/bin/perl -MJSON::PP -0777 -e '
    my $s=decode_json(scalar <STDIN>);
    die encode_json($s) unless ($s->{omlxPhase}//"") eq $ARGV[0] &&
      !!$s->{omlxActive} == $ARGV[1] && ($s->{omlxMemory}->{ceilingGB}//0)==$ARGV[2]
  ' "$@"
}
event() { echo "omlx.patches.mlx_lm_mtp.batch_generator - INFO - $*" >> "$log"; }
printf '%s1 ===\n' "$QWEN4_SERVER_LOG_START" > "$log"
stat -f '%i %z' "$log" > "$QWEN4_HOME/server.omlx-log"
cat >> "$log" <<'LOG'
omlx.process_memory_enforcer - WARNING - Metal cap (24.0GB, Apple max_recommended_working_set_size) is below the oMLX static ceiling (30.0GB)
omlx.engine_pool - WARNING - Qwen4-Exp PLE forced to SSD for test: resident 36.0GB leaves no room to serve prompts under the 28.0GB memory ceiling (mmap needs 20.0GB).
omlx.patches.mlx_vlm_qwen4_exp_compat - INFO - Qwen4-Exp PLE mode for /private/test: mmap
omlx.engine_pool - INFO - Loaded model: test (actual: 16.00GB, local estimate: 16.10GB)
LOG
locopus_metrics | /usr/bin/perl -MJSON::PP -0777 -e '
  my $s=decode_json(scalar <STDIN>)->{omlxMemory};
  die unless $s->{forced} && $s->{mode} eq "mmap" && $s->{metalCapGB}==24 && $s->{residentGB}==36.0 &&
    $s->{loadedGB}==16.0 && $s->{mappedGB}==20.0
'
/usr/bin/perl -e 'print "padding\n" x 70000' >> "$log"
event 'MTP path activated for uid=2'
check active 1 28.0
event 'MTP[2] parked for 128 standard tokens before re-entry probe'
event 'MTP[2] finish=parked tokens=90 cycles=40 accept=50/80'
check paused 0 28.0
event 'MTP[2] re-entry probe started after 128 standard tokens'
check probe 0 28.0
event 'MTP[2] re-entry probe succeeded'
check active 1 28.0
event 'Lightning MTP batch activated for 2 sequences'
check batch 1 28.0
event 'Lightning MTP batch parked: rows=2 standard_ms=40.000 cooldown=128'
event 'MTP[2] finish=batch-parked tokens=24 accept=10/20'
check paused 0 28.0
mv "$log" "$log.1"
echo 'omlx.server - INFO - Anthropic message: model=test, 60 tokens in 4.00s (20.0 tok/s)' > "$log"
check finished 0 28.0
printf '%s2 ===\n' "$QWEN4_SERVER_LOG_START" >> "$log"
check "" 0 0
echo 'OK: oMLX memory, rotation, MTP activation, parking, re-entry, completion and restart'
