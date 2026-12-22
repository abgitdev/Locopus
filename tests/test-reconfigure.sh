#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .work
root="$(mktemp -d "$PWD/.work/reconfigure.XXXXXX")"
export QWEN4_TEST_ARCH=arm64 QWEN4_TEST_CHIP='Apple M4' QWEN4_TEST_MACOS=26.4 QWEN4_TEST_MEM_GB=32
export HOME="$root/home" CFFIXED_USER_HOME="$root/home"
export QWEN4_TEST_PATH="$root/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export QWEN4_HOME="$root/runtime" QWEN4_LOG_DIR="$root/logs"
export QWEN4_STORE="$root/store" QWEN4_BUILD_APPS="$root/build"
export TMPDIR="$root/tmp"
mkdir -p "$HOME" "$TMPDIR" "$root/bin" "$root/old/Qwen4-35B-A3B-DFlash2"
printf GGUF > "$root/model.gguf"
printf 'Previously installed file' > "$root/old/Qwen4-35B-A3B-DFlash2/keep"
for exe in brew splash llama-server claude; do
    printf '#!/bin/bash\n[ "$1" = --version ] && echo "version: 1.0"\n' > "$root/bin/$exe"
done
printf '#!/bin/bash\nprintf "attempted\\n" > "$HOME/download"\nexit 22\n' > "$root/bin/curl"
cat > "$root/build" <<'BUILDER'
#!/bin/bash
set -eu
[ "$1" = --dest ]
dest="$2"
if [ "$#" -eq 4 ]; then [ "$3" = --stage ]; dest="$4"; fi
mkdir -p "$dest/Locopus.app/Contents/Resources/Tools"
touch "$dest/Locopus.app/Contents/Resources/Tools/.locopus-bundle"
[ ! -e "$HOME/fail-build" ]
BUILDER
chmod +x "$root/bin/"* "$root/build"
install() {
    /bin/bash lib/install.sh --json --model "$root/model.gguf" --engine "$1" \
        --apps-dir "$HOME/Applications" > "$root/$1.jsonl" 2> "$root/$1.stderr"
}
install llama
cp "$QWEN4_HOME/config.env" "$root/previous-config"
cp -p "$QWEN4_HOME/installation.complete" "$root/previous-marker"
cat > "$QWEN4_HOME/claude-config/settings.json" <<'JSON'
{
  "permissions": {
    "deny": ["WebSearch"]
  },
  "autoUpdates": false
}
JSON
cp "$QWEN4_HOME/claude-config/settings.json" "$root/previous-profile"
if install splash; then echo 'FAIL: unexpectedly installed Splash without DFlash2' >&2; exit 1; fi
grep -q '"errorCode":"DRAFT"' "$root/splash.jsonl"
test -s "$HOME/download"
if ! cmp -s "$root/previous-config" "$QWEN4_HOME/config.env"; then
    echo 'FAIL: failed engine setup changed the working configuration' >&2
    exit 1
fi
cmp "$root/previous-marker" "$QWEN4_HOME/installation.complete"
cmp "$root/previous-profile" "$QWEN4_HOME/claude-config/settings.json"
[ "$(stat -f %m "$root/previous-marker")" = "$(stat -f %m "$QWEN4_HOME/installation.complete")" ]
grep -qxF 'Previously installed file' "$root/old/Qwen4-35B-A3B-DFlash2/keep"
[ ! -e "$QWEN4_STORE/Qwen4-35B-A3B-DFlash2" ]
grep -q '^QWEN4_ENGINE="llama"$' "$QWEN4_HOME/config.env"
echo 'OK: failed DFlash2 download preserves configuration, completion marker and files'

# A failed application build must also leave the previous model and app in place.
printf 'previous app' > "$HOME/Applications/Locopus.app/keep"
printf GGUF > "$root/other-model.gguf"
touch "$HOME/fail-build"
if /bin/bash lib/install.sh --json --model "$root/other-model.gguf" --engine llama \
    --apps-dir "$HOME/Applications" > "$root/build-failed.jsonl" 2> "$root/build-failed.stderr"; then
    echo 'FAIL: setup succeeded after a failed build' >&2
    exit 1
fi
grep -q '"errorCode":"ICONS"' "$root/build-failed.jsonl"
cmp "$root/previous-config" "$QWEN4_HOME/config.env"
grep -qxF 'previous app' "$HOME/Applications/Locopus.app/keep"
[ "$(stat -f %m "$root/previous-marker")" = "$(stat -f %m "$QWEN4_HOME/installation.complete")" ]
[ -z "$(find "$HOME/Applications" -maxdepth 1 -name '.locopus-setup.*' -print)" ]
echo 'OK: failed application build preserves the previous app and configuration'

# Use a miniature pinned draft so migration tests never need the network or real weights.
unset QWEN4_STORE
mv "$HOME/fail-build" "$HOME/build-enabled"
mkdir -p "$root/fixture" "$root/MLX Qwen4-35B-A3B" "$root/GGUF"
cp -R bin lib "$root/fixture/"
legacy="$root/old/Qwen4-35B-A3B-DFlash2"
shared="$HOME/Models/DFlash2"
printf '{}' > "$legacy/config.json"
printf 'weights' > "$legacy/model.safetensors"
cat >> "$root/fixture/lib/draft.sh" <<STUB
QWEN4_DRAFT_WEIGHTS_SIZE=7
QWEN4_DRAFT_CONFIG_SHA256="$(shasum -a 256 "$legacy/config.json" | cut -d' ' -f1)"
QWEN4_DRAFT_WEIGHTS_SHA256="$(shasum -a 256 "$legacy/model.safetensors" | cut -d' ' -f1)"
STUB
cli="$root/fixture/bin/locopus"
printf 'QWEN4_DRAFT_DIR="%s"\n' "$legacy" >> "$QWEN4_HOME/config.env"
"$cli" status --json > "$root/before.json"
test ! -e "$shared"
printf '{}' > "$root/MLX Qwen4-35B-A3B/config.json"
printf 'mlx' > "$root/MLX Qwen4-35B-A3B/model.safetensors"
"$cli" select-model "$root/MLX Qwen4-35B-A3B" > "$root/model.log"
grep -qxF "QWEN4_DRAFT_DIR=\"$shared\"" "$QWEN4_HOME/config.env"
cmp "$legacy/config.json" "$shared/config.json"
cmp "$legacy/model.safetensors" "$shared/model.safetensors"
test ! -e "$shared/keep"
test -f "$legacy/keep"
mv "$root/old" "$root/offline"
printf GGUF > "$root/GGUF/Qwen4-35B-A3B.gguf"
cp -R "$root/offline/Qwen4-35B-A3B-DFlash2" "$root/GGUF/"
"$cli" select-model "$root/GGUF/Qwen4-35B-A3B.gguf" >> "$root/model.log"
grep -qxF "QWEN4_DRAFT_DIR=\"$shared\"" "$QWEN4_HOME/config.env"
"$cli" status --machine | grep -qx 'assist=ok'
printf 'QWEN4_DRAFT_DIR="%s"\n' "$legacy" >> "$QWEN4_HOME/config.env"
"$cli" status --machine | grep -qx 'assist=ok'
echo 'OK: verified DFlash2 migration, offline old model, shared draft across MLX and GGUF'

mv "$shared" "$root/verified"
cp "$root/previous-config" "$QWEN4_HOME/config.env"
mkdir "$shared"
printf 'personal' > "$shared/keep"
cp "$QWEN4_HOME/config.env" "$root/before-conflict"
if install splash; then echo 'FAIL: overwrote DFlash2 conflict' >&2; exit 1; fi
grep -q '"errorCode":"DRAFT_CONFLICT"' "$root/splash.jsonl"
cmp "$QWEN4_HOME/config.env" "$root/before-conflict"
grep -qxF 'personal' "$shared/keep"
mv "$shared" "$root/conflict"
source tests/fake-draft.sh
make_fake_draft "$shared"
install splash
grep -qxF "QWEN4_DRAFT_DIR=\"$shared\"" "$QWEN4_HOME/config.env"
if grep -qF " $shared" "$QWEN4_HOME/config.env"; then exit 1; fi
echo 'OK: shared folder conflicts preserve data, existing shared drafts are reused without claiming ownership'
