#!/bin/bash
set -euo pipefail
case "$#:${1:-}" in
    0:|1:--launcher|2:--launcher) ;;
    *) echo 'Usage: build.sh [--launcher [DIRECTORY]]' >&2; exit 64 ;;
esac
cd "$(dirname "$0")"
root="$PWD"
export MACOSX_DEPLOYMENT_TARGET=13.0
out="$root/.build"
export HOME="$out/home" CFFIXED_USER_HOME="$out/home" TMPDIR="$out/tmp"
export CLANG_MODULE_CACHE_PATH="$out/modules" SWIFT_MODULECACHE_PATH="$out/modules"
mkdir -p "$HOME" "$TMPDIR" "$CLANG_MODULE_CACHE_PATH"
QWEN4_ROOT="$(cd ../.. && pwd)"
. "$QWEN4_ROOT/lib/product.sh"
app="$root/$LOCOPUS_NAME.app"
# Optimize for size and leave local symbol names out of the binaries.
size=(-Osize -whole-module-optimization -Xlinker -dead_strip -Xlinker -x)
flags=()
if [[ "${1:-}" == --launcher ]]; then
    app="${2:-$root/Launcher}/$LOCOPUS_NAME.app"
    flags=(-D LAUNCHER)
fi
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources/ru.lproj"
for lang in ru en; do
    target="$contents/Resources/$lang.lproj"
    mkdir -p "$target"
    cat Resources/"$lang".lproj/*.strings > "$target/Localizable.strings"
    plutil -lint "$target/Localizable.strings"
    cp Resources/"$lang".lproj/Localizable.stringsdict "$target/"
    plutil -lint "$target/Localizable.stringsdict"
    cp Resources/"$lang".lproj/Guide.md "$target/"
done
cp Resources/ru.lproj/Shell* "$contents/Resources/ru.lproj/"
cp Resources/ShowTerminal.applescript "$contents/Resources/"
rm -f "$contents/Resources/THIRD_PARTY.md"
cp ../../LICENSE ../../THIRD_PARTY_NOTICES.md "$contents/Resources/"
cat > "$contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Locopus</string>
<key>CFBundleExecutable</key><string>Locopus</string>
<key>CFBundleIdentifier</key><string>local.locopus.installer</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>0.0.0</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>CFBundleIconFile</key><string>Locopus.icns</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppleEventsUsageDescription</key><string>Locopus brings your existing Claude Code session to the front in Terminal.</string>
</dict></plist>
PLIST
plutil -replace CFBundleShortVersionString -string "$LOCOPUS_VERSION" "$contents/Info.plist"
plutil -replace CFBundleVersion -string "$LOCOPUS_BUILD" "$contents/Info.plist"
plutil -insert LocopusRepository -string "$LOCOPUS_REPOSITORY" "$contents/Info.plist"
cp Resources/UpdateKey.pub "$contents/Resources/"
cp ../resources/Locopus.icns "$contents/Resources/Locopus.icns"
if [[ "${1:-}" == --launcher ]]; then
    plutil -replace CFBundleIdentifier -string "$LOCOPUS_ID" "$contents/Info.plist"
    tools="$contents/Resources/Tools"
    mkdir -p "$tools/bin" "$tools/lib" "$tools/app"
    cp ../build-apps.sh "$tools/app/"
    touch "$tools/.locopus-bundle"
    cp ../../lib/log-writer.pl ../../lib/omlx-draft.pl ../../lib/no-pictures.pl "$tools/lib/"
    swiftc "${size[@]}" -file-prefix-map "$root"=. Tools/Cleanup.swift -o "$contents/MacOS/Cleanup"
    cp ../../bin/locopus "$tools/bin/"
    # Older updaters require this executable path before replacing the app.
    cat > "$tools/bin/qwen4" <<'SH'
#!/bin/bash
[ "${1:-}" = session ] || exit 2
exec "$(dirname "$0")/locopus" "$@"
SH
    chmod 755 "$tools/bin/qwen4"
    for part in common language desktop events product mtp omlx metrics engine-update optional-programs server session draft autostop serve-wrapper remove-native install installer-bridge; do
        cp "../../lib/$part.sh" "$tools/lib/"
    done
fi
plutil -lint "$contents/Info.plist"
swiftc "${size[@]}" ${flags[@]+"${flags[@]}"} -file-prefix-map "$root"=. Sources/*.swift -o "$contents/MacOS/Locopus"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
