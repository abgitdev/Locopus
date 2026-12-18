#!/bin/bash
# Verify the installation before moving its registered files to the Trash.
QWEN4_ROOT="$(cd "$(dirname "$0")/.." && pwd)" || exit 1
for part in common draft server session; do
  . "$QWEN4_ROOT/lib/$part.sh" || exit 1
done
. "$QWEN4_ROOT/lib/events.sh"
LOCOPUS_EVENTS=jsonl
remove_step=1
remove_error() {
  locopus_event uninstall "$remove_step" 2 remove failed remove.error "$1"
  exit 1
}
locopus_event uninstall 1 2 check started remove.check ""
[ "$1" = --json ] && [ "$2" = --yes ] || remove_error CONFIRM
shift 2
purge=no
programs=()
for option in "$@"; do
  case "$option" in
    --purge) purge=yes ;;
    --remove-splash|--remove-llama-server|--remove-claude) programs+=("${option#--remove-}") ;;
    *) remove_error ARGUMENTS ;;
  esac
done
[ -f "$QWEN4_ROOT/.locopus-bundle" ] || remove_error BUNDLE
app="${QWEN4_ROOT%/Contents/Resources/Tools}"
[ "$app" = "/Applications/$LOCOPUS_NAME.app" ] || [ "$app" = "$HOME/Applications/$LOCOPUS_NAME.app" ] || remove_error BUNDLE
[ "$QWEN4_HOME" = "$LOCOPUS_DATA" ] && [ "$QWEN4_LOG_DIR" = "$LOCOPUS_LOGS" ] || remove_error BUNDLE
[ ! -L "$LOCOPUS_DATA" ] && [ ! -L "$LOCOPUS_LOGS" ] || remove_error BUNDLE
qwen4_lock || remove_error ACTIVE
trap 'if [ "$(cat "$QWEN4_LOCKDIR/pid" 2>/dev/null)" = "$$" ]; then qwen4_unlock; fi' EXIT
qwen4_load_config
[ -z "$(qwen4_server_pid)" ] && [ "$(qwen4_clients_count)" = 0 ] || remove_error ACTIVE
qwen4_stop_helpers
# Do not move the runtime while a wrapper or helper is still shutting down.
for ((attempt=0; attempt<30; attempt++)); do
  if ! ps -ww -axo command= | awk -v root="$QWEN4_ROOT/" '
    index($0, root) && /\/(autostop|serve-wrapper)\.sh|\/qwen4 (session|run|claude)( |$)/ { found=1 }
    END { exit !found }'; then break; fi
  sleep 0.1
done
[ "$attempt" -lt 30 ] && [ "$(qwen4_clients_count)" = 0 ] || remove_error ACTIVE
files=()
if [ "$purge" = yes ]; then
  qwen4_check_model || remove_error MODEL
  while IFS= read -r item; do
    files+=("$item")
  done < <(qwen4_owned_files)
fi
cleanup="$app/Contents/MacOS/Cleanup"
targets=("${files[@]}" "$LOCOPUS_LOGS" "$LOCOPUS_DATA" "$app")
LOCOPUS_MODEL="$QWEN4_MODEL_PATH" "$cleanup" --check "${targets[@]}" || remove_error TRASH
if [ "${#programs[@]}" -gt 0 ]; then
  . "$QWEN4_ROOT/lib/optional-programs.sh" || remove_error PROGRAMS
  locopus_check_programs "${programs[@]}" || remove_error PROGRAMS
fi
locopus_event uninstall 1 2 check completed remove.check ""
remove_step=2
locopus_event uninstall 2 2 remove started remove.move ""
if [ "${#programs[@]}" -gt 0 ]; then
  locopus_remove_programs "${programs[@]}" || remove_error PROGRAMS
fi
rc=0
LOCOPUS_MODEL="$QWEN4_MODEL_PATH" "$cleanup" "${targets[@]}" || rc=$?
case "$rc" in 0) ;; 2) remove_error ROLLBACK ;; *) remove_error TRASH ;; esac
locopus_event uninstall 2 2 remove finished remove.done ""
exit 0
