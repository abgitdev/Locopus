#!/bin/bash
set -euo pipefail
[ "$PWD" = "$1" ] && [ "$HOME" = "$PWD/home" ] || exit 1
base="$PWD/brew-test"
export QWEN4_TEST_PATH="$base/bin:$QWEN4_TEST_PATH" QWEN4_HOME="$base/data"
mkdir -p "$base/bin" "$QWEN4_HOME/clients"
bin/locopus port auto >/dev/null
cat > "$base/bin/brew" <<'STUB'
#!/bin/bash
set -eu
# An explicit update comes first, so a release from the same day is visible.
if [ "${1:-}" = update ]; then
  [ "${2:-}" = --quiet ] && [ "$#" = 2 ] || exit 1
  echo update >> "$HOME/brew-updates"
  exit 0
fi
if [ "${1:-}" = --cache ]; then echo "$HOME/HomebrewCache"; exit 0; fi
# The newest version, as the engine updates window asks for it.
if [ "${1:-}" = info ]; then
  [ "$HOMEBREW_NO_AUTO_UPDATE" = 1 ] && [ "$2" = --json=v2 ] && [ "$3" = --formula ] || exit 1
  printf '{"formulae":[{"versions":{"stable":"%s"},"revision":0}]}\n' "$(cat "$HOME/release")"
  exit 0
fi
[ "$HOMEBREW_NO_AUTO_UPDATE" = 1 ] && [ "$HOMEBREW_NO_INSTALL_CLEANUP" = 1 ] && [ "$HOMEBREW_NO_INSTALLED_DEPENDENTS_CHECK" = 1 ] || exit 1
[ "$1" = upgrade ] && [ "$2" = --formula ] && [ "$#" = 3 ] || exit 1
case "$3" in
  incoai/tap/splash) exe=splash; pkg=splash ;;
  llama.cpp) exe=llama-server; pkg=llama.cpp ;;
  *) exit 1 ;;
esac
echo "$3" >> "$HOME/upgrades"
ln -sfn "../Cellar/$pkg/$(cat "$HOME/release")/bin/$exe" "$(dirname "$0")/$exe"
STUB
# The formulas Homebrew installs from, as the updates window reads them.
cat > "$base/bin/curl" <<'STUB'
#!/bin/bash
release="$(cat "$HOME/release")"
case "${*: -1}" in
  https://raw.githubusercontent.com/incoai/homebrew-tap/HEAD/Formula/splash.rb)
    printf 'class Splash < Formula\n  url "https://github.com/incoai/splash/releases/download/%s/splash-%s.tar.gz"\n' "$release" "$release" ;;
  https://raw.githubusercontent.com/Homebrew/homebrew-core/HEAD/Formula/l/llama.cpp.rb)
    printf 'class LlamaCpp < Formula\n  url "https://github.com/ggml-org/llama.cpp.git",\n      tag:      "v%s",\n      revision: "abc"\n  revision 1\n' "$release" ;;
  *) exec /usr/bin/curl "$@" ;;
esac
STUB
chmod +x "$base/bin/brew" "$base/bin/curl"
for id in splash llama; do
  if [ "$id" = splash ]; then pkg=splash; exe=splash; else pkg=llama.cpp; exe=llama-server; fi
  for n in 0 1 2 3; do
    path="$base/Cellar/$pkg/$n/bin"
    mkdir -p "$path"
    cat > "$path/$exe" <<'STUB'
#!/bin/bash
case "$*" in
  --version) echo test ;;
  'serve --help') echo '--model --model-dir --draft-model --offline --host --port --max-context --max-concurrent-requests --idle-release --mmproj --language-only --max-memory --max-cache-disk --no-webui' ;;
  # The real CLI looks for a running server before it passes --help to the agent.
  'claude --help') echo 'error: No ready Splash server at http://127.0.0.1:8000.' >&2; exit 1 ;;
  --help) echo '--spec-type draft-mtp --kv-unified' ;;
  *) touch "$HOME/unexpected"; exit 1 ;;
esac
STUB
    if [ "$n" = 3 ]; then printf '#!/bin/bash\necho incompatible\n' > "$path/$exe"; fi
    chmod +x "$path/$exe"
  done
  ln -s "../Cellar/$pkg/1/bin/$exe" "$base/bin/$exe"
  echo 2 > "$HOME/release"
  bash -c 'exec -a "locopus session" sleep 60' & client=$!
  sleep 0.3; touch "$QWEN4_HOME/clients/$client"
  if bin/locopus update-engine "$id"; then exit 1; fi
  kill "$client"; wait "$client" 2>/dev/null || :; rm "$QWEN4_HOME/clients/$client"
  [ "$(bin/locopus engine-version "$id")" = '1|' ]
  cache="$HOME/HomebrewCache"; mkdir -p "$cache/downloads"
  for file in "$pkg--2.tar.gz" "${pkg}_bottle_manifest--2" "$pkg-other--2.tar.gz"; do
    echo x > "$cache/downloads/abc--$pkg-2-$file"; ln -s "downloads/abc--$pkg-2-$file" "$cache/$file"
  done
  # A version another program runs stays.
  busy=""; if [ "$id" = llama ]; then bash -c "exec -a '$base/Cellar/$pkg/0/bin/$exe' sleep 60" & busy=$!; sleep 0.3; fi
  bin/locopus update-engine "$id"
  [ "$(bin/locopus engine-version "$id")" = '2|1' ]
  if [ -n "$busy" ]; then [ -d "$base/Cellar/$pkg/0" ]; kill "$busy"; wait "$busy" 2>/dev/null || :
  else [ ! -e "$base/Cellar/$pkg/0" ]; fi
  [ -d "$base/Cellar/$pkg/1" ] && [ -d "$base/Cellar/$pkg/3" ]
  [ "$(cd "$cache"; echo *--* downloads/*)" = "$pkg-other--2.tar.gz downloads/abc--$pkg-2-$pkg-other--2.tar.gz" ]
  rm -rf "$cache"
  bin/locopus restore-engine "$id"
  [ "$(bin/locopus engine-version "$id")" = '1|' ]
  echo 3 > "$HOME/release"
  if bin/locopus update-engine "$id"; then exit 1; fi
  [ "$(bin/locopus engine-version "$id")" = '1|' ]
  [ "$(bin/locopus engine-latest "$id")" = 3 ]
done
[ "$(bin/locopus engine-latest splash online)" = 3 ] && [ "$(bin/locopus engine-latest llama online)" = 3_1 ]
if bin/locopus engine-latest other online; then exit 1; fi
# One refresh serves every update made within 30 minutes; an older one is repeated.
[ "$(wc -l < "$HOME/upgrades")" -eq 4 ] && [ "$(wc -l < "$HOME/brew-updates")" -eq 1 ]
touch -t 202001010000 "$QWEN4_HOME/engine-refresh.done"
if bin/locopus update-engine splash; then exit 1; fi
[ "$(wc -l < "$HOME/brew-updates")" -eq 2 ]
[ ! -e "$HOME/unexpected" ]
echo 'OK: simulated Splash and llama.cpp updates with a stopped server, newest version from local data and from the formulas, active session refusal, incompatible release, rollback and one Homebrew refresh per 30 minutes'

# A missing engine is installed from the same window and becomes removable with Locopus.
mv "$base/bin/brew" "$base/brew-updates"
cat > "$base/bin/brew" <<'BREW'
#!/bin/bash
case "$*" in
  --cache) echo "$HOME/HomebrewCache" ;;
  'install incoai/tap/splash') [ ! -e "$HOME/offline" ] && ln -sfn ../Cellar/splash/1/bin/splash "$(dirname "$0")/splash" ;;
  'install llama.cpp') [ ! -e "$HOME/offline" ] && ln -sfn ../Cellar/llama.cpp/1/bin/llama-server "$(dirname "$0")/llama-server" ;;
  *) echo "$*" >> "$HOME/unexpected"; exit 1 ;;
esac
BREW
chmod +x "$base/bin/brew"
# Without the stand-in engines of the other tests.
full_path="$QWEN4_TEST_PATH"; QWEN4_TEST_PATH="$base/bin:/usr/bin:/bin:/usr/sbin:/sbin"
for id in splash llama; do
  exe=splash; [ "$id" = splash ] || exe=llama-server
  rm "$base/bin/$exe"; rm -f "$QWEN4_HOME/$exe.pin"; echo 2 > "$QWEN4_HOME/$exe.previous"
  touch "$HOME/offline"
  if bin/locopus update-engine "$id"; then exit 1; fi
  [ ! -e "$base/bin/$exe" ]; rm "$HOME/offline"
  bin/locopus update-engine "$id"
  [ "$(bin/locopus engine-version "$id")" = '1|' ]
done
grep -qx 'QWEN4_INSTALLED_PROGRAMS="splash llama"' "$QWEN4_HOME/config.env"
rm "$base/bin/splash"
if QWEN4_TEST_CHIP='Apple M1 Pro' bin/locopus update-engine splash; then exit 1; fi
[ ! -e "$base/bin/splash" ] && [ ! -e "$HOME/unexpected" ]
ln -s ../Cellar/splash/1/bin/splash "$base/bin/splash"; mv "$base/brew-updates" "$base/bin/brew"
QWEN4_TEST_PATH="$full_path"
echo 'OK: a missing engine is installed from the updates window, a failed install changes nothing, Splash needs an M3'

# Never invoke the actual package manager or Trash in this test.
export QWEN4_ROOT="$PWD" PATH="$QWEN4_TEST_PATH"
mkdir -p "$HOME/.local/bin" "$HOME/.local/share/claude/versions"
cp "$base/bin/brew" "$HOME/.local/share/claude/versions/1.2.3"
ln -s "$HOME/.local/share/claude/versions/1.2.3" "$HOME/.local/bin/claude"
cat > "$base/bin/brew" <<'BREW'
#!/bin/bash
set -eu
case "$*" in
  --cache) echo "$HOME/HomebrewCache"; exit ;;
  'deps --formula incoai/tap/splash') printf 'one\nshared\n'; exit ;;
  'deps --formula llama.cpp') exit 1 ;;
  'autoremove --dry-run') printf '==> Would autoremove 2 unneeded formulae:\none\nstranger\n'; exit ;;
esac
[ "$1" = uninstall ] && [ "$2" = --formula ] && [ "$HOMEBREW_NO_AUTOREMOVE" = 1 ] || exit 1
case "${*:3}" in
  '--force incoai/tap/splash') exe=splash ;;
  '--force llama.cpp') exe=llama-server ;;
  one) echo one >> "$HOME/removed-dependencies"; exit ;;
  *) echo "$*" >> "$HOME/unexpected"; exit 1 ;;
esac
unlink "$(dirname "$0")/$exe"
BREW
printf '#!/bin/bash\nexit 1\n' > "$base/bin/pgrep"
printf '#!/bin/bash\nmv "$1" "$HOME/trashed-cli"\n' > "$base/bin/trash"
chmod +x "$base/bin/"{brew,pgrep,trash}
[ "$(command -v brew)" = "$base/bin/brew" ] && [ "$(command -v trash)" = "$base/bin/trash" ] || exit 1
. lib/server.sh
. lib/optional-programs.sh
[ "$(locopus_programs | wc -l)" -eq 3 ]
[ -z "$(QWEN4_INSTALLED_PROGRAMS='' locopus_owned_programs)" ]
[ "$(QWEN4_INSTALLED_PROGRAMS='llama' locopus_owned_programs)" = llama-server ]
[ "$(QWEN4_INSTALLED_PROGRAMS='splash claude' locopus_owned_programs)" = $'splash\nclaude' ]
if locopus_remove_programs unknown; then exit 1; fi
mkdir -p "$HOME/SystemCache/splash-ane" "$HOME/SystemCache/foreign" "$HOME/HomebrewCache/downloads"
for file in splash llama.cpp one shared; do
  echo x > "$HOME/HomebrewCache/downloads/abc--$file--1.tar.gz"; ln -s "downloads/abc--$file--1.tar.gz" "$HOME/HomebrewCache/$file--1"
done
locopus_remove_programs llama-server
[ ! -L "$base/bin/llama-server" ] && [ -L "$base/bin/splash" ] && [ -L "$HOME/.local/bin/claude" ] || exit 1
[ -d "$HOME/SystemCache/splash-ane" ] && [ ! -e "$HOME/removed-dependencies" ]
locopus_remove_programs splash claude
[ -f "$HOME/trashed-cli" ] && [ ! -L "$HOME/.local/bin/claude" ] && [ -z "$(locopus_programs)" ] || exit 1
[ "$(ls "$HOME/SystemCache")" = foreign ] && [ "$(cat "$HOME/removed-dependencies")" = one ] && [ ! -e "$HOME/unexpected" ] || exit 1
[ "$(cd "$HOME/HomebrewCache"; echo *--* downloads/*)" = 'shared--1 downloads/abc--shared--1.tar.gz' ] || exit 1
echo "OK: optional program removal isolated, explicit selection, foreign names rejected, caches and unneeded dependencies removed"
