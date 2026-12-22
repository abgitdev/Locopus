#!/bin/bash
# Stop the engine after an uninterrupted idle period without sessions or requests.
QWEN4_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$QWEN4_ROOT/lib/common.sh"
. "$QWEN4_ROOT/lib/draft.sh"
. "$QWEN4_ROOT/lib/server.sh"
. "$QWEN4_ROOT/lib/session.sh"
qwen4_load_config
QWEN4_COMPONENT="autostop"

minutes="$QWEN4_AUTOSTOP_MINUTES"
case "$minutes" in ''|*[!0-9]*|0) exit 0 ;; esac
limit=$((minutes * 60))
echo $$ > "$QWEN4_HOME/autostop.pid"
# An exiting watcher must leave a replacement watcher’s PID file intact.
trap '[ "$(cat "$QWEN4_HOME/autostop.pid" 2>/dev/null)" = "$$" ] && rm -f "$QWEN4_HOME/autostop.pid"' EXIT

idle_since=""
oom_seen="$(qwen4_server_log_tail 400 | grep -c 'memory ran out')"
oom_start="$oom_seen"
while :; do
  sleep 20
  [ -n "$(qwen4_server_pid)" ] || exit 0
  [ "$(cat "$QWEN4_HOME/autostop.pid" 2>/dev/null)" = "$$" ] || exit 0
  state="$(qwen4_server_state)"
  busy_clients=0
  { [ "$(qwen4_clients_count)" -gt 0 ] || [ "$(qwen4_server_clients)" -gt 0 ]; } && busy_clients=1
  # With no clients, stop Splash before it reloads the model after an out-of-memory kill.
  oom_now="$(qwen4_server_log_tail 400 | grep -c 'memory ran out')"
  if [ "$oom_now" -gt "$oom_seen" ] && [ $busy_clients = 0 ]; then
    qwen4_lock || continue
    [ "$(cat "$QWEN4_HOME/autostop.pid" 2>/dev/null)" = "$$" ] || { qwen4_unlock; exit 0; }
    qwen4_log 'idle stop: macOS ran out of memory and stopped the engine; no windows remain'
    printf '=== Locopus: idle stop after an out-of-memory error ===\n' | locopus_write_log "$QWEN4_SERVER_LOG"
    qwen4_server_stop >/dev/null
    qwen4_unlock
    exit 0
  fi
  # Repeated out-of-memory kills can loop even with active sessions.
  if [ $((oom_now - oom_start)) -ge 2 ]; then
    qwen4_lock || continue
    [ "$(cat "$QWEN4_HOME/autostop.pid" 2>/dev/null)" = "$$" ] || { qwen4_unlock; exit 0; }
    qwen4_log 'idle stop: the model ran out of memory twice; close memory-intensive apps before retrying'
    printf '=== Locopus: stopped after two out-of-memory errors ===\n' | locopus_write_log "$QWEN4_SERVER_LOG"
    qwen4_server_stop >/dev/null
    qwen4_unlock
    exit 0
  fi
  oom_seen="$oom_now"
  # Allow the first load up to 15 minutes. An engine reload can count as idle.
  stuck=0
  if [ "$state" = starting ]; then
    st="$(cat "$QWEN4_STARTFILE" 2>/dev/null)"
    [ -n "$st" ] && [ $(( $(qwen4_now) - st )) -gt 900 ] && stuck=1
  fi
  if { [ "$state" = starting ] && [ $stuck = 0 ]; } || [ $busy_clients = 1 ]; then
    idle_since=""
    continue
  fi
  [ -n "$idle_since" ] || { idle_since="$(qwen4_now)"; qwen4_log "$(printf 'no session windows; idle stop in %s min' "$minutes")"; }
  if [ $(( $(qwen4_now) - idle_since )) -ge "$limit" ]; then
    # Recheck activity under the start lock before stopping.
    qwen4_lock || continue
    [ "$(cat "$QWEN4_HOME/autostop.pid" 2>/dev/null)" = "$$" ] || { qwen4_unlock; exit 0; }
    if [ "$(qwen4_clients_count)" -gt 0 ] || [ "$(qwen4_server_clients)" -gt 0 ]; then
      qwen4_unlock; idle_since=""; continue
    fi
    qwen4_log "$(printf 'idle stop: no session windows for %s min; stopping the server' "$minutes")"
    printf '=== Locopus: idle stop after %s min without windows ===\n' "$minutes" | locopus_write_log "$QWEN4_SERVER_LOG"
    qwen4_server_stop >/dev/null
    qwen4_unlock
    exit 0
  fi
done
