# Use the app's language choice when provided, otherwise use the shell locale.
case "${LOCOPUS_LANGUAGE:-${LC_ALL:-${LC_MESSAGES:-${LANG:-en}}}}" in
  ru|ru[_-]*|ru.*) LOCOPUS_SHELL_LANGUAGE=ru ;;
  *) LOCOPUS_SHELL_LANGUAGE=en ;;
esac
case "$QWEN4_ROOT" in
  */Contents/Resources/Tools) LOCOPUS_SHELL_RESOURCES="${QWEN4_ROOT%/Tools}/ru.lproj" ;;
  *) LOCOPUS_SHELL_RESOURCES="$QWEN4_ROOT/app/native/Resources/ru.lproj" ;;
esac

locopus_text() {
  local text="$1" translated
  if [ "$LOCOPUS_SHELL_LANGUAGE" = ru ] && [ -r "$LOCOPUS_SHELL_RESOURCES/Shell.tsv" ]; then
    translated="$(LC_ALL=C LOCOPUS_TEXT_KEY="$text" /usr/bin/awk -F '\t' '
      $1 == ENVIRON["LOCOPUS_TEXT_KEY"] { print $2; exit }
    ' "$LOCOPUS_SHELL_RESOURCES/Shell.tsv")"
    [ -z "$translated" ] || text="$translated"
  fi
  printf '%s' "$text"
}

locopus_printf() {
  local format
  format="$(locopus_text "$1")"
  shift
  # Formats come from the program or its bundled translation table.
  printf "$format" "$@"
}

locopus_shell_help() {
  [ "$LOCOPUS_SHELL_LANGUAGE" = ru ] && [ -f "$LOCOPUS_SHELL_RESOURCES/Shell-$1.txt" ] &&
    cat "$LOCOPUS_SHELL_RESOURCES/Shell-$1.txt"
}
