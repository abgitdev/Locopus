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
  local bin="$1" help flag
  "$bin" --version >/dev/null 2>&1 || return 1
  if [ "$exe" = splash ]; then
    # Check only the serve options Locopus passes. Agent commands such as `splash claude`
    # forward --help to the agent after finding a running server, and updates run with
    # the server stopped.
    help="$("$bin" serve --help 2>&1)" || return 1
    for flag in --model --model-dir --draft-model --offline --host --port --max-context \
      --max-concurrent-requests --idle-release --mmproj --language-only --max-memory \
      --max-cache-disk --no-webui; do
      [[ "$help" = *"$flag"* ]] || { qwen4_log "update-engine: $bin serve lacks $flag"; return 1; }
    done
  else
    help="$("$bin" --help 2>&1)" && [[ "$help" = *draft-mtp* && "$help" = *--spec-type* && "$help" = *--kv-unified* ]] ||
      { qwen4_log "update-engine: $bin lacks draft-mtp, --spec-type or --kv-unified"; return 1; }
  fi
}
# Keep the last lines of a failed Homebrew command in the launcher log.
locopus_brew_logged() {
  local out rc
  out="$("$@" </dev/null 2>&1)"; rc=$?
  [ "$rc" = 0 ] || qwen4_log "$(printf '%s failed (%s): %s' "$*" "$rc" "$(printf '%s' "$out" | tail -3 | tr '\n' ' ')")"
  return "$rc"
}
# Uninstall offers to remove what Locopus installed.
locopus_mark_installed() {
  case " $QWEN4_INSTALLED_PROGRAMS " in *" $1 "*) return 0 ;; esac
  QWEN4_INSTALLED_PROGRAMS="${QWEN4_INSTALLED_PROGRAMS:+$QWEN4_INSTALLED_PROGRAMS }$1"
  qwen4_set_config QWEN4_INSTALLED_PROGRAMS "$QWEN4_INSTALLED_PROGRAMS"
}
# Homebrew keeps the archive of a program it has installed: 104 MB for Splash.
locopus_drop_downloads() {
  local cache link target
  cache="$(brew --cache 2>/dev/null)" && [ -n "$cache" ] || return 0
  for link in "$cache/$1"--* "$cache/$1"_bottle_manifest--*; do
    [ -L "$link" ] || continue
    target="$(readlink "$link")"
    case "$target" in */*/*) ;; downloads/*--"$1"-*) rm -f "$cache/$target" ;; esac
    rm -f "$link"
  done
}
# An update keeps the replaced version ($3) for a rollback. Remove the versions before it.
locopus_drop_old_versions() {
  local keg version
  keg="$(qwen4_keg_bin "$1" "$2")" || return 0
  keg="${keg%/*/bin/*}"
  for keg in "$keg"/*; do
    version="${keg##*/}"
    [ "$version" != "$2" ] && [ "$version" != "$3" ] && qwen4_keg_bin "$1" "$version" >/dev/null || continue
    [ "$(printf '%s\n' "$version" "$3" | sort -V | head -1)" = "$version" ] || continue
    # Another app may still run it.
    ! pgrep -f "$keg/" >/dev/null || continue
    rm -rf "$keg" && qwen4_log "update-engine: removed $keg"
  done
}
# `brew update` downloads Homebrew's whole catalog, over a minute on a slow network, so a
# refresh from the last 30 minutes is reused.
locopus_engine_refresh() {
  [ -z "$(/usr/bin/find "$QWEN4_HOME/engine-refresh.done" -mmin -30 2>/dev/null)" ] || return 0
  locopus_brew_logged brew update --quiet && /usr/bin/touch "$QWEN4_HOME/engine-refresh.done"
}
# oMLX is not in Homebrew's catalog. Print "version|url|sha256" of its newest release for this macOS.
locopus_omlx_release() {
  curl --disable --fail --silent --location --proto =https --proto-redir =https --connect-timeout 10 --max-time 30 \
    'https://api.github.com/repos/jundot/omlx/releases?per_page=20' </dev/null 2>/dev/null | /usr/bin/perl -MJSON::PP -e '
    local $/;
    my $releases = eval { decode_json(scalar <STDIN>) };
    ref $releases eq "ARRAY" or exit 1;
    my ($best, $line) = (0, "");
    for my $release (@$releases) {
      # Release candidates are not always marked as such: take plain version numbers only.
      next if $release->{draft} || $release->{prerelease} || $release->{tag_name} !~ /\Av((\d+)\.(\d+)\.(\d+))\z/;
      my ($version, $rank) = ($1, ($2 * 1000 + $3) * 1000 + $4);
      next if $rank <= $best;
      for my $file (@{$release->{assets}}) {
        my ($first, $last) = $file->{name} =~ /\AoMLX-[\w.]+-macos(\d+)(?:-(\d+))?[\w.-]*\.dmg\z/ or next;
        next if $ARGV[0] < $first || $ARGV[0] > ($last // $first);
        my ($sum) = ($file->{digest} // "") =~ /\Asha256:([0-9a-f]{64})\z/ or next;
        my ($url) = $file->{browser_download_url} =~ m{\A(https://github\.com/jundot/omlx/releases/download/[\w./-]+)\z} or next;
        ($best, $line) = ($rank, "$version|$url|$sum");
      }
    }
    $best or exit 1;
    print $line;
  ' "$(sw_vers -productVersion | cut -d. -f1)"
}
# Install or update the oMLX app. Its published checksum and its author's signature must match
# before it replaces anything.
locopus_install_omlx() (
  local release version url sum app dir stage current download=""
  release="$(locopus_omlx_release)" || { qwen4_log 'oMLX: could not read the list of releases'; return 1; }
  IFS='|' read -r version url sum <<< "$release"
  if app="$(qwen4_omlx_app)"; then
    current="$("$app/Contents/MacOS/omlx-cli" --version 2>/dev/null)"
    # A release candidate may be newer than the newest release.
    [ "$(printf '%s\n' "$current" "$version" | sort -V | tail -1)" != "$current" ] || return 0
    ! pgrep -f "$app/Contents/" >/dev/null || { qwen4_log 'oMLX: the app is open'; return 1; }
  else
    app=/Applications/oMLX.app
    [ -w /Applications ] && [ -z "${QWEN4_TEST_PATH:-}" ] || app="$HOME/Applications/oMLX.app"
    [ ! -e "$app" ] && [ ! -L "$app" ] || { qwen4_log "oMLX: $app is in the way"; return 1; }
  fi
  dir="${app%/*}"
  rm -rf "$dir"/.locopus-omlx.??????
  mkdir -p "$dir" && stage="$(mktemp -d "$dir/.locopus-omlx.XXXXXX")" && mkdir "$stage/image" || return 1
  # A cancelled setup must not wait for the download to end.
  trap '[ -z "$download" ] || kill "$download"; hdiutil detach -force "$stage/image" >/dev/null 2>&1; rm -rf "$stage"' EXIT
  trap 'exit 1' INT TERM HUP
  qwen4_log "oMLX: downloading $url"
  curl --disable --fail --silent --show-error --location --proto =https --proto-redir =https --retry 3 \
    --connect-timeout 15 --output "$stage/oMLX.dmg" "$url" </dev/null &
  download=$!
  wait "$download" || return 1
  download=""
  [ "$(shasum -a 256 < "$stage/oMLX.dmg" | cut -d' ' -f1)" = "$sum" ] || { qwen4_log 'oMLX: the checksum does not match'; return 1; }
  hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$stage/image" "$stage/oMLX.dmg" >/dev/null 2>&1 &&
    ditto "$stage/image/oMLX.app" "$stage/oMLX.app" || { qwen4_log 'oMLX: could not copy the app'; return 1; }
  codesign --verify --deep --strict \
    -R '=anchor apple generic and identifier "app.omlx" and certificate leaf[subject.OU] = "PSK5Q5T46L"' "$stage/oMLX.app" ||
    { qwen4_log 'oMLX: the signature does not match'; return 1; }
  [ "$("$stage/oMLX.app/Contents/MacOS/omlx-cli" --version 2>/dev/null)" = "$version" ] &&
    qwen4_omlx_ok "$stage/oMLX.app/Contents/MacOS/omlx-cli" ||
    { qwen4_log 'oMLX: the new version does not start'; return 1; }
  if [ -n "$current" ]; then qwen4_rename "$stage/oMLX.app" "$app" swap; else qwen4_rename "$stage/oMLX.app" "$app"; fi || return 1
  qwen4_log "oMLX: ${current:-none} → $version in $dir"
)
locopus_save_version() {
  (umask 077; printf '%s\n' "$2" > "$1.tmp.$$" && mv -f "$1.tmp.$$" "$1")
}
locopus_engine_action() {
  local action="$1" exe formula current previous pin saved new path
  case "$2" in
    splash) exe=splash; formula=incoai/tap/splash ;;
    llama) exe=llama-server; formula=llama.cpp ;;
    omlx) exe=omlx; [ "$action" = update-engine ] || return 64 ;;
    *) return 64 ;;
  esac
  pin="$QWEN4_HOME/$exe.pin"; saved="$QWEN4_HOME/$exe.previous"
  if [ "$action" != engine-version ]; then
    qwen4_lock || return 1
    trap 'qwen4_unlock' EXIT
    [ -z "$(qwen4_server_pid)" ] && [ "$(qwen4_clients_count)" = 0 ] || return 1
    case "$(qwen4_server_state)" in stopped|failed) ;; *) return 1 ;; esac
  fi
  if [ "$exe" = omlx ]; then
    qwen4_omlx_app >/dev/null; new=$?
    locopus_install_omlx || return 1
    [ "$new" = 0 ] || locopus_mark_installed omlx
    return
  fi
  # Nothing to update yet: install it the way setup does.
  if [ "$action" = update-engine ] && [ -z "$(qwen4_engine_bin "$exe")" ]; then
    [ "$exe" != splash ] || qwen4_splash_supported || return 1
    command -v brew >/dev/null || { qwen4_log 'update-engine: Homebrew is missing'; return 1; }
    rm -f "$pin" "$saved"
    locopus_brew_logged brew install "$formula" || return 1
    hash -r
    locopus_mark_installed "$2" || return 1
    locopus_drop_downloads "${formula##*/}"
    path="$(qwen4_engine_bin "$exe")" && locopus_engine_check "$path"
    return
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
  # Automatic updates run at most daily, so a release from the same day needs an explicit update.
  locopus_engine_refresh || return 1
  HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 HOMEBREW_NO_INSTALLED_DEPENDENTS_CHECK=1 \
    locopus_brew_logged brew upgrade --formula "$formula" || return 1
  new="$(locopus_keg_version "$exe" "$(command -v "$exe")")" || return 1
  path="$(qwen4_keg_bin "$exe" "$new")" && locopus_engine_check "$path" || return 1
  if [ "$new" != "$current" ]; then
    locopus_save_version "$saved" "$current" || return 1
    locopus_drop_old_versions "$exe" "$new" "$current"
  fi
  rm -f "$pin"
  locopus_drop_downloads "${formula##*/}"
}
# The newest version in Homebrew's local data, as the keg folder names it (with a revision suffix).
locopus_engine_latest() {
  local formula
  case "$1" in
    splash) formula=incoai/tap/splash ;;
    llama) formula=llama.cpp ;;
    *) return 64 ;;
  esac
  HOMEBREW_NO_AUTO_UPDATE=1 brew info --json=v2 --formula "$formula" </dev/null 2>/dev/null | /usr/bin/perl -MJSON::PP -e '
    local $/;
    my $info = eval { decode_json(scalar <STDIN>) } or exit 1;
    my $formula = $info->{formulae}[0] or exit 1;
    my $version = $formula->{versions}{stable} // "";
    $version =~ /\A[a-zA-Z0-9][a-zA-Z0-9._+-]*\z/ or exit 1;
    my $revision = $formula->{revision} // 0;
    print $revision ? "${version}_$revision" : $version;
  '
}
# The newest version, read from the formula Homebrew installs from, in about a second.
locopus_engine_online() {
  local url
  case "$1" in
    omlx) url="$(locopus_omlx_release)" || return 1; printf '%s' "${url%%|*}"; return 0 ;;
    splash) url=https://raw.githubusercontent.com/incoai/homebrew-tap/HEAD/Formula/splash.rb ;;
    llama) url=https://raw.githubusercontent.com/Homebrew/homebrew-core/HEAD/Formula/l/llama.cpp.rb ;;
    *) return 64 ;;
  esac
  curl --disable --fail --silent --location --proto =https --proto-redir =https \
    --connect-timeout 10 --max-time 20 "$url" </dev/null 2>/dev/null | /usr/bin/perl -e '
    local $/;
    my $formula = <STDIN> // exit 1;
    # Top-level stanzas only: an explicit version, a release download, or a git tag.
    my ($version) = $formula =~ /^  version "([^"]+)"/m;
    ($version) = $formula =~ m{^  url "[^"]*/releases/download/v?([^/"]+)/}m unless defined $version;
    ($version) = $formula =~ /^  url "[^"]+",\s+tag:\s+"v?([^"]+)"/m unless defined $version;
    defined $version && $version =~ /\A[a-zA-Z0-9][a-zA-Z0-9._+-]*\z/ or exit 1;
    my ($revision) = $formula =~ /^  revision (\d+)$/m;
    print $revision ? "${version}_$revision" : $version;
  '
}
