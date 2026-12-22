#!/bin/bash
# Build one disk image and derive the signed updater payload from the mounted copy.
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
QWEN4_ROOT="$(cd ../.. && pwd)"
. "$QWEN4_ROOT/lib/product.sh"
dest="${1:?Unused output directory required}"
signer="${2:-}"
[[ "$dest" = /* && ! -e "$dest" && ! -L "$dest" && ( -z "$signer" || -x "$signer" ) ]] || exit 64
mkdir -p "$root/.build/tmp"
mkdir "$dest"
export TMPDIR="$root/.build/tmp"
work="$(mktemp -d "$root/.build/package.XXXXXX")"
mkdir -p "$work/image" "$work/mount"
image="$dest/Locopus-$LOCOPUS_VERSION.dmg"
archive="$dest/Locopus-build$LOCOPUS_BUILD.zip"
mounted=0
detach() { if [ "$mounted" = 1 ]; then hdiutil detach "$work/mount"; mounted=0; fi; }
trap detach EXIT
"$root/build.sh" --launcher "$work/image"
ln -s /Applications "$work/image/Applications"
hdiutil create -quiet -srcfolder "$work/image" -volname "Locopus $LOCOPUS_VERSION" -format UDZO -imagekey zlib-level=9 -fs HFS+ "$image"
hdiutil verify "$image" > "$work/verify.log"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$work/mount" "$image"
mounted=1
app="$work/mount/Locopus.app"
codesign --verify --deep --strict "$app"
cmp "$app/Contents/Resources/UpdateKey.pub" "$root/Resources/UpdateKey.pub"
if [ -z "$signer" ]; then
    detach
    shasum -a 256 "$image"
    exit 0
fi
ditto -c -k --keepParent --norsrc "$app" "$archive"
mkdir "$work/expanded"
ditto -x -k "$archive" "$work/expanded"
diff -qr "$app" "$work/expanded/Locopus.app"
codesign --verify --deep --strict "$work/expanded/Locopus.app"
detach
size="$(stat -f %z "$archive")"
digest="$(shasum -a 256 "$archive" | cut -d ' ' -f1)"
printf '{"schema":1,"repository":"%s","version":"%s","build":%d,"bytes":%d,"sha256":"%s","archive":"%s"}\n' \
  "$LOCOPUS_REPOSITORY" "$LOCOPUS_VERSION" "$LOCOPUS_BUILD" "$size" "$digest" "${archive##*/}" > "$dest/update.json"
"$signer" sign "$root/Resources/UpdateKey.pub" "$archive" "$dest/update.json" "$dest/update.sig"
cd "$dest"
shasum -a 256 "${image##*/}" "${archive##*/}" update.json update.sig > SHA256SUMS
shasum -a 256 -c SHA256SUMS
