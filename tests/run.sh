#!/bin/bash
# Run the tests on a Mac with Apple silicon and Xcode. Usage: tests/run.sh [shell|app]
# Small stand-ins replace the engines, models and downloads.
set -u
cd "$(dirname "$0")/.." || exit 1
root="$PWD"
logs="$root/.work/logs"
mkdir -p "$logs"
failed=()

# Some tests depend on timing: a failed one gets a second attempt, and the output says so.
run() {
  local name="$1" start=$SECONDS note=""
  shift
  if ! "$@" > "$logs/$name.log" 2>&1; then
    printf 'RETRY %s\n' "$name"
    tail -n 20 "$logs/$name.log"
    note=", second attempt"
    if ! "$@" > "$logs/$name.log" 2>&1; then
      printf 'FAIL  %s\n' "$name"
      cat "$logs/$name.log"
      failed+=("$name")
      return 1
    fi
  fi
  printf 'OK    %s (%d s%s)\n' "$name" "$((SECONDS - start))" "$note"
}

shell_tests() {
  local name
  for name in project-files shell-language log-bounds omlx-metrics claude-download model-search \
    muse-priority reconfigure omlx core; do
    run "$name" /bin/bash "tests/test-$name.sh"
  done
  run lifecycle /usr/bin/python3 -B tests/test-lifecycle.py
}

events() { /bin/bash Tests/stream.sh > .build/events.jsonl; }

app_tests() {
  cd "$root/app/native" || return 1
  local out="$PWD/.build"
  local app="$out/Locopus.app"
  export HOME="$out/home" CFFIXED_USER_HOME="$out/home" TMPDIR="$out/tmp"
  export CLANG_MODULE_CACHE_PATH="$out/modules" SWIFT_MODULECACHE_PATH="$out/modules"
  mkdir -p "$HOME" "$TMPDIR"
  run build ./build.sh || return 1
  rm -rf "$app"
  mv Locopus.app "$app"
  run app-files /bin/bash ../../tests/test-project-files.sh "$app"
  run events events
  run check-build swiftc Sources/Language.swift Sources/Progress.swift Sources/Requirements.swift \
    Tests/main.swift -o "$out/check" && run check "$out/check" "$app"
  run integration-build swiftc -Osize -whole-module-optimization -D RENDER_TEST Sources/*.swift \
    Tests/Integration.swift -o "$out/integration" &&
    run integration /bin/bash Tests/integration.sh "$out/integration"
  rm -rf "$out"/native-test.* "$out"/auxiliary-test.*
}

case "${1:-all}" in
  shell) shell_tests ;;
  app) app_tests ;;
  all) shell_tests; app_tests ;;
  *) echo 'Usage: tests/run.sh [shell|app]' >&2; exit 64 ;;
esac

if [ "${#failed[@]}" -gt 0 ]; then
  printf 'Failed: %s\n' "${failed[*]}"
  exit 1
fi
echo 'All tests passed.'
