#!/bin/bash
# Arguments are the PID file, exit status file, engine path and engine arguments.
PIDFILE="$1"; EXITFILE="$2"; shift 2
QWEN4_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
QWEN4_HOME="${PIDFILE%/*}"
if [ -n "${LOCOPUS_SERVER_LOG:-}" ]; then
  exec > >(/usr/bin/perl "$QWEN4_ROOT/lib/log-writer.pl" "$LOCOPUS_SERVER_LOG" >/dev/null 2>&1) 2>&1
fi

child=""; keeper=""
# Install the signal trap before starting the engine.
trap '[ -z "$child" ] || kill -TERM "$child" 2>/dev/null' TERM HUP
trap '[ -z "$child" ] || kill -INT "$child" 2>/dev/null' INT
# Bash ignores INT in asynchronous jobs. Reset it before exec so the engine receives it.
/usr/bin/perl -e '$SIG{INT} = "DEFAULT"; $SIG{TERM} = "DEFAULT"; exec @ARGV or die "exec: $!"' "$@" &
child=$!
echo "$child" > "$PIDFILE"
# Opt-in: schedule the engine as the foreground app (xnu PRIO_DARWIN_ROLE 6, role UI_FOCAL 1).
# The role stays across the exec into the engine, but Splash runs its native engine as a child
# process, which does not inherit it. Pass the role on until it is switched off or the engine exits.
if [ "${LOCOPUS_HIGH_PRIORITY:-}" = 1 ]; then
  if /usr/bin/perl -e 'setpriority(6, $ARGV[0], 1) or exit 1' "$child" 2>/dev/null; then
    /usr/bin/perl -e '
      while (sleep 5) {
        exit unless getpriority(6, $ARGV[0]) == 1;
        setpriority(6, $_, 1) for split " ", `/usr/bin/pgrep -P $ARGV[0]`;
      }' "$child" >/dev/null 2>&1 &
    keeper=$!
  else echo "=== Locopus: could not raise the engine priority ==="; fi
fi

rc=0
while kill -0 "$child" 2>/dev/null; do
  wait "$child"; rc=$?
done
# A signal may interrupt wait before Bash receives the child’s final status.
wait "$child" 2>/dev/null; last=$?
[ "$last" != 127 ] && rc=$last
[ -z "$keeper" ] || kill "$keeper" 2>/dev/null

# The stopping CLI holds the lock and cleans up requested stops.
STOPMARK="$QWEN4_HOME/stop.requested"
current="$(cat "$PIDFILE" 2>/dev/null)"
if { [ "$current" = "$child" ] || [ "$current" = "$$" ]; } && [ -f "$STOPMARK" ]; then
  rc=0
  rm -f "$STOPMARK"
  echo "$rc $(date +%s)" > "$EXITFILE"
else
  . "$QWEN4_ROOT/lib/common.sh"
  . "$QWEN4_ROOT/lib/server.sh"
  if qwen4_lock; then
    # Only the current instance may change shared runtime state.
    current="$(cat "$PIDFILE" 2>/dev/null)"
    if [ "$current" = "$child" ] || [ "$current" = "$$" ]; then
      echo "$rc $(date +%s)" > "$EXITFILE"
      qwen4_clear_server_runtime
      rm -f "$PIDFILE"
    fi
    qwen4_unlock
  fi
fi
printf '=== Locopus: server exited with code %s at %s ===\n' "$rc" "$(date '+%Y-%m-%d %H:%M:%S')"
exit 0
