# Inventory only the two Homebrew formulas and the native Claude CLI for this user.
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
locopus_check_programs() {
  local available exe
  [ "$#" -gt 0 ] || return 0
  available="$(locopus_programs)"
  for exe in "$@"; do
    printf '%s\n' "$available" | grep -qxF -- "$exe" || return 1
    # Refuse to uninstall an executable in use, including another local server.
    case "$exe" in
      splash) pgrep -x splash >/dev/null || pgrep -f '/splash/[^ ]*/(install/launcher|server/server)\.py' >/dev/null || continue ;;
      llama-server) pgrep -x "$exe" >/dev/null || continue ;;
      claude) command -v trash >/dev/null || return 1
              pgrep -x "$exe" >/dev/null || continue ;;
      *) return 1 ;;
    esac
    return 1
  done
}
locopus_remove_programs() {
  local exe formula target link="$HOME/.local/bin/claude"
  locopus_check_programs "$@" || return 1
  for exe in "$@"; do
    case "$exe" in
      splash) formula=incoai/tap/splash ;;
      llama-server) formula=llama.cpp ;;
      claude)
        target="$(locopus_claude_target)" || return 1
        trash "$target" >/dev/null || return 1
        [ ! -e "$target" ] && [ -L "$link" ] && [ ! -e "$link" ] && unlink "$link" || return 1
        rmdir "$HOME/.local/share/claude/versions" "$HOME/.local/share/claude" 2>/dev/null || :
        continue ;;
      *) return 1 ;;
    esac
    HOMEBREW_NO_AUTOREMOVE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 HOMEBREW_NO_AUTO_UPDATE=1 \
      brew uninstall --formula "$formula" </dev/null >/dev/null || return 1
    if locopus_keg_version "$exe" "$(command -v "$exe")" >/dev/null; then return 1; fi
  done
}
