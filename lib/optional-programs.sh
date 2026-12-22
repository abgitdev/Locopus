# Inventory only the two Homebrew formulas, the oMLX app and the native Claude CLI for this user.
# Never consult project configuration to choose an executable to delete.
. "$QWEN4_ROOT/lib/engine-update.sh"
locopus_claude_target() {
  local link="$HOME/.local/bin/claude" target version
  [ -L "$link" ] && [ -x "$link" ] || return 1
  target="$(/usr/bin/perl -MCwd=abs_path -e 'print abs_path($ARGV[0]) // ""' "$link")"
  version="${target##*/}"
  [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1
  [ "$target" = "$HOME/.local/share/claude/versions/$version" ] && [ -f "$target" ] || return 1
  printf '%s' "$target"
}
locopus_programs() {
  local exe
  for exe in splash llama-server; do
    if locopus_keg_version "$exe" "$(command -v "$exe")" >/dev/null; then echo "$exe"; fi
  done
  if qwen4_omlx_app >/dev/null; then echo omlx; fi
  if locopus_claude_target >/dev/null; then echo claude; fi
}
locopus_owned_programs() {
  local exe key
  while IFS= read -r exe; do
    key="$exe"
    [ "$exe" != llama-server ] || key=llama
    case " $QWEN4_INSTALLED_PROGRAMS " in *" $key "*) printf '%s\n' "$exe" ;; esac
  done < <(locopus_programs)
  return 0
}
# Explain a refusal or failure to the caller and in the launcher log.
locopus_program_name() {
  case "$1" in splash) printf 'Splash' ;; llama-server) printf 'llama.cpp' ;; omlx) printf 'oMLX' ;; claude) printf 'Claude Code' ;; *) printf '%s' "$1" ;; esac
}
locopus_program_error() {
  local format="$1" exe="$2"
  shift 2
  # Pass a detail only to formats that have a place for it; printf repeats a format for extra arguments.
  LOCOPUS_PROGRAM_ERROR="$(locopus_printf "$format" "$(locopus_program_name "$exe")" "$@")"
  qwen4_log "$(printf "uninstall: $format" "$exe" "$@")"
}
locopus_check_programs() {
  local available exe target
  LOCOPUS_PROGRAM_ERROR=""
  [ "$#" -gt 0 ] || return 0
  available="$(locopus_programs)"
  for exe in "$@"; do
    printf '%s\n' "$available" | grep -qxF -- "$exe" ||
      { locopus_program_error '%s was not found where Locopus installs it.' "$exe"; return 1; }
    # Refuse to uninstall an executable in use, including another local server.
    case "$exe" in
      splash) pgrep -x splash >/dev/null || pgrep -f '/splash/[^ ]*/(install/launcher|server/server)\.py' >/dev/null || continue ;;
      llama-server) pgrep -x "$exe" >/dev/null || continue ;;
      omlx) command -v trash >/dev/null || { locopus_program_error 'The trash command is missing, so %s stays installed.' "$exe"; return 1; }
            pgrep -f "$(qwen4_omlx_app)/Contents/" >/dev/null || pgrep -x omlx-server >/dev/null || continue ;;
      claude) command -v trash >/dev/null || { locopus_program_error 'The trash command is missing, so %s stays installed.' "$exe"; return 1; }
              # Only the file that would be trashed counts: Claude Code inside other apps is a separate copy.
              target="$(locopus_claude_target)" && [ -n "$(/usr/sbin/lsof -t -- "$target" 2>/dev/null)" ] || continue ;;
      *) return 1 ;;
    esac
    locopus_program_error '%s is running. Quit it and retry.' "$exe"
    return 1
  done
}
# Engines keep caches in the private cache folder macOS gives every user.
locopus_user_cache() {
  if [ -n "${QWEN4_TEST_PATH:-}" ]; then printf '%s/SystemCache' "$HOME"; else getconf DARWIN_USER_CACHE_DIR; fi
}
# Of the listed packages, remove those Homebrew itself reports as no longer needed.
locopus_drop_dependencies() {
  local unneeded name
  [ -n "$1" ] || return 0
  unneeded="$(brew autoremove --dry-run </dev/null 2>/dev/null | grep -Fx -- "$1" || :)"
  # shellcheck disable=SC2086
  [ -n "$unneeded" ] && locopus_brew_logged brew uninstall --formula $unneeded || return 0
  for name in $unneeded; do locopus_drop_downloads "${name##*/}"; done
}
locopus_remove_programs() {
  local exe formula target out needs cache link="$HOME/.local/bin/claude"
  cache="$(locopus_user_cache)"; cache="${cache%/}"
  locopus_check_programs "$@" || return 1
  for exe in "$@"; do
    case "$exe" in
      splash) formula=incoai/tap/splash ;;
      llama-server) formula=llama.cpp ;;
      omlx)
        target="$(qwen4_omlx_app)" || { locopus_program_error '%s was not found where Locopus installs it.' "$exe"; return 1; }
        out="$(trash "$target" 2>&1 >/dev/null)" && [ ! -e "$target" ] ||
          { locopus_program_error 'Could not move %s to the Trash: %s' "$exe" "$(printf '%s' "$out" | tail -1)"; return 1; }
        [ -z "$cache" ] || rm -rf "$cache/app.omlx"
        # The app's own settings follow when Locopus installed it and no downloaded model is among them.
        case " $QWEN4_INSTALLED_PROGRAMS " in *" omlx "*)
          if [ -d "$HOME/.omlx" ] && [ ! -L "$HOME/.omlx" ] && [ -z "$(ls -A "$HOME/.omlx/models" 2>/dev/null)" ]; then
            trash "$HOME/.omlx" >/dev/null 2>&1 || qwen4_log 'uninstall: could not move ~/.omlx to the Trash'
          fi ;;
        esac
        continue ;;
      claude)
        target="$(locopus_claude_target)" || { locopus_program_error '%s was not found where Locopus installs it.' "$exe"; return 1; }
        out="$(trash "$target" 2>&1 >/dev/null)" ||
          { locopus_program_error 'Could not move %s to the Trash: %s' "$exe" "$(printf '%s' "$out" | tail -1)"; return 1; }
        [ ! -e "$target" ] && [ -L "$link" ] && [ ! -e "$link" ] && unlink "$link" ||
          { locopus_program_error 'Could not remove the %s command link.' "$exe"; return 1; }
        rmdir "$HOME/.local/share/claude/versions" "$HOME/.local/share/claude" 2>/dev/null || :
        continue ;;
      *) return 1 ;;
    esac
    export HOMEBREW_NO_AUTOREMOVE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 HOMEBREW_NO_AUTO_UPDATE=1
    needs="$(brew deps --formula "$formula" </dev/null 2>/dev/null)" || needs=""
    # --force removes every version, with the one kept for a rollback.
    out="$(brew uninstall --formula --force "$formula" </dev/null 2>&1)" ||
      { locopus_program_error 'Homebrew could not uninstall %s: %s' "$exe" "$(printf '%s' "$out" | grep -v '^[[:space:]]*$' | tail -1)"; return 1; }
    if locopus_keg_version "$exe" "$(command -v "$exe")" >/dev/null; then
      locopus_program_error 'Homebrew still lists %s after uninstalling it.' "$exe"; return 1
    fi
    [ "$exe" != splash ] || [ -z "$cache" ] || rm -rf "$cache/splash-ane"
    locopus_drop_downloads "${formula##*/}"
    locopus_drop_dependencies "$needs"
  done
}
