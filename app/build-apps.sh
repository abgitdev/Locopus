#!/bin/bash
# Build and verify away from the destination, then swap only our own bundle.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
QWEN4_ROOT="$root"
. "$root/lib/language.sh"
dest=""
stage=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --dest) dest="$2" ;;
    --stage) stage="$2" ;;
    --root) root="$2" ;;
    *) echo "$(locopus_printf 'Unknown option: %s' "$1")" >&2; exit 2 ;;
  esac
  shift 2
done
[ -n "$dest" ] || { echo "$(locopus_text 'Provide --dest DIRECTORY.')" >&2; exit 2; }
QWEN4_ROOT="$root"
. "$root/lib/product.sh"
mkdir -p "$dest"
dest="$(cd "$dest" && pwd -P)"
source_app=""
if [ -f "$root/.locopus-bundle" ]; then
  source_app="$(cd "$root/../../.." && pwd -P)"
  codesign --verify --deep --strict "$source_app"
  [ "$source_app" != "$dest/$LOCOPUS_NAME.app" ] || exit 0
fi
target="$dest/$LOCOPUS_NAME.app"
if [ -e "$target" ] || [ -L "$target" ]; then
  [ ! -L "$target" ] && [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$target/Contents/Info.plist" 2>/dev/null)" = "$LOCOPUS_ID" ] || {
    echo "$(locopus_text 'The destination already contains another app with this name.')" >&2; exit 1; }
  if [ -n "$source_app" ]; then
    previous="$(plutil -extract CFBundleVersion raw "$target/Contents/Info.plist")"
    [[ "$previous" =~ ^[0-9]+$ ]] && [ "$previous" -le "$LOCOPUS_BUILD" ] || exit 1
    cmp -s "$source_app/Contents/Resources/UpdateKey.pub" "$target/Contents/Resources/UpdateKey.pub" || exit 1
  fi
fi
work="$(mktemp -d "$dest/.locopus-build.XXXXXX")"
cleanup() {
  if [ -d "$work/previous.app" ]; then
    if [ ! -e "$target" ]; then mv "$work/previous.app" "$target" || return; else return; fi
  fi
  find "$work" -depth -delete
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP
if [ -n "$source_app" ]; then
  /usr/bin/ditto "$source_app" "$work/$LOCOPUS_NAME.app"
else
  "$root/app/native/build.sh" --launcher "$work"
fi
codesign --verify --deep --strict "$work/$LOCOPUS_NAME.app"
if [ -n "$stage" ]; then
  [ -d "$stage" ] && [ ! -L "$stage" ] && [ ! -e "$stage/$LOCOPUS_NAME.app" ]
  mv "$work/$LOCOPUS_NAME.app" "$stage/"
  exit 0
fi
if [ -d "$target" ]; then mv "$target" "$work/previous.app"; fi
mv "$work/$LOCOPUS_NAME.app" "$target"
if [ -d "$work/previous.app" ]; then find "$work/previous.app" -depth -delete; fi
locopus_printf 'Built: %s\n' "$target"
