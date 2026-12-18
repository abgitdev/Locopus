# shellcheck shell=bash
# Updates are explicit, serialized with startup, and scoped to a single formula.
locopus_keg_version() {
  local path version
  path="$(/usr/bin/perl -MCwd=abs_path -e 'print abs_path($ARGV[0]) // ""' "$2")" || return 1
  version="${path%/bin/*}"; version="${version##*/}"
  [ -n "$path" ] && [ "$path" = "$(qwen4_keg_bin "$1" "$version")" ] || return 1
  printf '%s' "$version"
}
locopus_engine_check() {
  local bin="$1" help
  "$bin" --version >/dev/null 2>&1 || return 1
  if [ "$exe" = splash ]; then
    help="$("$bin" serve --help 2>&1)" || return 1
    [[ "$help" = *--draft-model* && "$help" = *--model-dir* && "$help" = *--offline* ]] || return 1
    help="$("$bin" claude --help 2>&1)" && [[ "$help" = *--port* ]]
  else
    help="$("$bin" --help 2>&1)" && [[ "$help" = *draft-mtp* && "$help" = *--spec-type* && "$help" = *--kv-unified* ]]
  fi
}
locopus_save_version() {
  (umask 077; printf '%s\n' "$2" > "$1.tmp.$$" && mv -f "$1.tmp.$$" "$1")
}
locopus_engine_action() {
  local action="$1" exe formula current previous pin saved new path
  case "$2" in
    splash) exe=splash; formula=incoai/tap/splash ;;
    llama) exe=llama-server; formula=llama.cpp ;;
    *) return 64 ;;
  esac
  pin="$QWEN4_HOME/$exe.pin"; saved="$QWEN4_HOME/$exe.previous"
  if [ "$action" != engine-version ]; then
    qwen4_lock || return 1
    trap 'qwen4_unlock' EXIT
    [ -z "$(qwen4_server_pid)" ] && [ "$(qwen4_clients_count)" = 0 ] || return 1
    case "$(qwen4_server_state)" in stopped|failed) ;; *) return 1 ;; esac
  fi
  current="$(locopus_keg_version "$exe" "$(qwen4_engine_bin "$exe")")" || return 1
  previous="$(cat "$saved" 2>/dev/null)"
  if [ "$current" = "$previous" ] || ! qwen4_keg_bin "$exe" "$previous" >/dev/null; then previous=""; fi
  case "$action" in
    engine-version) printf '%s|%s\n' "$current" "$previous"; return 0 ;;
    restore-engine)
      path="$(qwen4_keg_bin "$exe" "$previous")" && locopus_engine_check "$path" || return 1
      locopus_save_version "$pin" "$previous" || return 1
      rm -f "$saved"
      return 0 ;;
    update-engine) ;;
    *) return 64 ;;
  esac
  # Keep Locopus on the previous keg until the new CLI passes its checks.
  locopus_save_version "$pin" "$current" || return 1
  HOMEBREW_NO_INSTALL_CLEANUP=1 HOMEBREW_NO_INSTALLED_DEPENDENTS_CHECK=1 \
    brew upgrade --formula "$formula" </dev/null >/dev/null || return 1
  new="$(locopus_keg_version "$exe" "$(command -v "$exe")")" || return 1
  path="$(qwen4_keg_bin "$exe" "$new")" && locopus_engine_check "$path" || return 1
  if [ "$new" != "$current" ]; then locopus_save_version "$saved" "$current" || return 1; fi
  rm -f "$pin"
}
