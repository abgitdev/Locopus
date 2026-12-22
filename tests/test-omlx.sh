#!/bin/bash
# oMLX: choosing a release, installing, updating, refusing a bad file, cancelling and removing it, and DFlash2 for Muse.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$ROOT/.work"; T="$(mktemp -d "$ROOT/.work/omlx-test.XXXXXX")" || exit 1
[[ "$T" == "$ROOT/.work/omlx-test."?????? ]] || exit 1
trap 'for m in "$T"/home/Applications/.locopus-omlx.*/image; do [ -d "$m" ] && hdiutil detach -force "$m" >/dev/null 2>&1; done; rm -rf "$T"' EXIT
FAILED=0
pass() { echo "PASS $1"; }
bad() { echo "FAIL $1"; FAILED=1; }
check() { local n="$1"; shift; if "$@" >/dev/null 2>&1; then pass "$n"; else bad "$n"; fi; }
refuse() { local n="$1"; shift; if "$@" >/dev/null 2>&1; then bad "$n"; else pass "$n"; fi; }
export HOME="$T/home" QWEN4_HOME="$T/data" QWEN4_LOG_DIR="$T/log" LOCOPUS_LANGUAGE=en
export QWEN4_TEST_PATH="$T/stubs:/usr/bin:/bin:/usr/sbin:/sbin" QWEN4_TEST_SEARCH_ROOTS="$T/none"
mkdir -p "$HOME" "$QWEN4_HOME" "$QWEN4_LOG_DIR" "$T/stubs" "$T/files"
. "$ROOT/lib/common.sh"; . "$ROOT/lib/draft.sh"; . "$ROOT/lib/server.sh"; . "$ROOT/lib/optional-programs.sh"
PATH="$QWEN4_TEST_PATH"
APP="$HOME/Applications/oMLX.app"; L="$ROOT/bin/locopus"

# A disk image with a small stand-in for the app.
image() {
  local d="$T/src-$1"
  mkdir -p "$d/oMLX.app/Contents/MacOS"
  printf '#!/bin/bash\ncase "$*" in --version) echo %s ;; "serve --help") echo "%s" ;; *) sleep 30 ;; esac\n' "$1" "$2" > "$d/oMLX.app/Contents/MacOS/omlx-cli"
  chmod +x "$d/oMLX.app/Contents/MacOS/omlx-cli"
  hdiutil create -quiet -fs HFS+ -volname oMLX -srcfolder "$d" "$T/files/$1.dmg"
}
image 0.8.8 --headless & image 0.8.10 --headless & image 0.8.11 --nothing & wait
sum() { shasum -a 256 < "$T/files/$1.dmg" | cut -d' ' -f1; }
asset() { printf '{"name":"oMLX-%s-%s.dmg","digest":"sha256:%s","browser_download_url":"https://github.com/jundot/omlx/releases/download/v%s/oMLX-%s-%s.dmg"}' "$1" "$2" "$3" "$1" "$1" "$2"; }
release() { printf '{"tag_name":"%s","draft":false,"prerelease":%s,"assets":[%s]}' "$1" "$2" "$3"; }
zero="$(printf '0%.0s' $(seq 64))"
newest() { # the newest full release and its checksum; everything else in the list must be passed over
  printf '[%s,%s,%s,%s,%s]' "$(release v0.9.0rc1 false "$(asset 0.9.0rc1 macos26-27 "$zero")")" \
    "$(release v0.9.1 true "$(asset 0.9.1 macos26-27 "$zero")")" "$(release v0.9.2 false "$(asset 0.9.2 macos15-sequoia "$zero")")" \
    "$(release v0.8.7 false "$(asset 0.8.7 macos26-27 "$zero")")" \
    "$(release "v$1" false "$(asset "$1" macos15-sequoia "$zero"),$(asset "$1" macos26-27 "$2")")" > "$T/releases.json"
}
cat > "$T/stubs/curl" <<STUB
#!/bin/bash
case "\${*: -1}" in
  https://api.github.com/repos/jundot/omlx/releases*) [ ! -e "$T/offline" ] && cat "$T/releases.json" ;;
  https://github.com/jundot/omlx/releases/download/*)
    [ ! -e "$T/slow" ] || { echo \$\$ > "$T/started"; exec sleep 60; }
    while [ "\$1" != --output ]; do shift; done
    v="\${3#*download/v}"; cp "$T/files/\${v%%/*}.dmg" "\$2" ;;
  *) printf 000; exit 22 ;;
esac
STUB
cat > "$T/stubs/codesign" <<STUB
#!/bin/bash
[ ! -e "$T/bad-signature" ] && [ "\$*" = "--verify --deep --strict -R =anchor apple generic and identifier \"app.omlx\" and certificate leaf[subject.OU] = \"PSK5Q5T46L\" \${*: -1}" ]
STUB
printf '#!/bin/bash\n[ ! -e "%s/major" ] && echo 27.3 || cat "%s/major"\n' "$T" "$T" > "$T/stubs/sw_vers"
printf '#!/bin/bash\nmkdir -p "%s/trash" && mv "$1" "%s/trash/"\n' "$T" "$T" > "$T/stubs/trash"
chmod +x "$T/stubs/"*
clean() { [ -z "$(ls -A "$HOME/Applications" 2>/dev/null | grep -v '^oMLX.app$')" ] && ! mount | grep -q "$T"; }

newest 0.8.8 "$(sum 0.8.8)"
check 'the newest full release for this macOS' [ "$(locopus_omlx_release)" = "0.8.8|https://github.com/jundot/omlx/releases/download/v0.8.8/oMLX-0.8.8-macos26-27.dmg|$(sum 0.8.8)" ]
echo 15.6 > "$T/major"; check 'macOS 15 gets its own file' [ "$(locopus_omlx_release | cut -d'|' -f1)" = 0.9.2 ]
echo 14.8 > "$T/major"; refuse 'macOS 14 has no file' locopus_omlx_release; rm "$T/major"
check 'the updates window reads the version' [ "$("$L" engine-latest omlx online)" = 0.8.8 ]

# The command the oMLX app leaves in the home folder counts only while its app is there.
mkdir -p "$HOME/.omlx/bin"
printf "#!/bin/sh\nexport OMLX_CLI=1\nexec '%s/gone/oMLX.app/Contents/MacOS/omlx-cli' \"\$@\"\n" "$T" > "$HOME/.omlx/bin/omlx"; chmod +x "$HOME/.omlx/bin/omlx"
refuse 'a leftover command is not oMLX' qwen4_omlx_bin
mkdir -p "$T/gone"; cp -R "$T/src-0.8.8/oMLX.app" "$T/gone/"
check 'the command leads to its app' [ "$(qwen4_omlx_bin)" = "$T/gone/oMLX.app/Contents/MacOS/omlx-cli" ]
rm -rf "$T/gone"

# Nothing is left behind and nothing is installed when the file is not the published one.
newest 0.8.8 "$zero"; refuse 'a wrong checksum is refused' "$L" update-engine omlx; check 'nothing is left' eval 'clean && [ ! -e "$APP" ]'
newest 0.8.8 "$(sum 0.8.8)"
touch "$T/bad-signature"; refuse 'a wrong signature is refused' "$L" update-engine omlx; check 'nothing is left' eval 'clean && [ ! -e "$APP" ]'; rm "$T/bad-signature"
mv "$T/stubs/codesign" "$T/codesign"; refuse 'the real check refuses an unsigned app' "$L" update-engine omlx; check 'nothing is left' eval 'clean && [ ! -e "$APP" ]'; mv "$T/codesign" "$T/stubs/codesign"
touch "$T/offline"; refuse 'no connection is a failure' "$L" update-engine omlx; rm "$T/offline"
newest 0.8.11 "$(sum 0.8.11)"; refuse 'a release without --headless is refused' "$L" update-engine omlx; check 'nothing is left' eval 'clean && [ ! -e "$APP" ]'
newest 0.8.8 "$(sum 0.8.8)"

# Cancelling in the middle of the download.
touch "$T/slow"
locopus_install_omlx & job=$!
for _ in $(seq 80); do [ -s "$T/started" ] && break; sleep 0.1; done
check 'the download started' [ -e "$T/started" ]
pkill -TERM -P $job; kill -TERM $job; wait $job 2>/dev/null
for _ in $(seq 20); do clean && break; sleep 0.1; done
check 'a cancelled download stops and leaves nothing' eval 'clean && ! kill -0 "$(cat "$T/started")"'; rm -f "$T/slow" "$T/started"

"$L" update-engine omlx > "$T/out" 2>&1; rc=$?
check 'oMLX is installed' eval '[ $rc = 0 ] && [ "$("$L" omlx-version)" = 0.8.8 ] && clean'
check 'it counts as installed by Locopus' [ "$("$L" program-list --owned)" = omlx ]
check 'the app offers it' eval '"$L" status --json | grep -q "\"omlxAvailable\":true"'
newest 0.8.10 "$(sum 0.8.10)"
"$APP/Contents/MacOS/omlx-cli" run & open=$!; sleep 0.3
refuse 'an open oMLX is not replaced' "$L" update-engine omlx; check 'the old version stays' eval '[ "$("$L" omlx-version)" = 0.8.8 ] && clean'
refuse 'an open oMLX is not removed' locopus_check_programs omlx
pkill -P $open; kill $open; wait $open 2>/dev/null
check 'oMLX is updated' eval '"$L" update-engine omlx && [ "$("$L" omlx-version)" = 0.8.10 ] && clean'
newest 0.8.8 "$(sum 0.8.8)"; check 'a newer version is kept' eval '"$L" update-engine omlx && [ "$("$L" omlx-version)" = 0.8.10 ]'
refuse 'oMLX has no rollback' "$L" restore-engine omlx
qwen4_load_config
mkdir -p "$HOME/.omlx/models/his-model" "$HOME/SystemCache/app.omlx" "$HOME/SystemCache/foreign"; cp -R "$APP" "$T/copy.app"
check 'removal moves it to the Trash' eval 'locopus_remove_programs omlx && [ ! -e "$APP" ] && [ -d "$T/trash/oMLX.app" ]'
check 'its cache goes, his models stay' eval '[ "$(ls "$HOME/SystemCache")" = foreign ] && [ -d "$HOME/.omlx/models/his-model" ]'
rmdir "$HOME/.omlx/models/his-model"; rm -rf "$T/trash"
cp -R "$T/copy.app" "$APP"; owned="$QWEN4_INSTALLED_PROGRAMS"; QWEN4_INSTALLED_PROGRAMS=""
check 'settings of an oMLX he installed stay' eval 'locopus_remove_programs omlx && [ -d "$HOME/.omlx" ]'; rm -rf "$T/trash"
mv "$T/copy.app" "$APP"; QWEN4_INSTALLED_PROGRAMS="$owned"
check 'settings of ours go to the Trash' eval 'locopus_remove_programs omlx && [ ! -e "$HOME/.omlx" ] && [ -d "$T/trash/.omlx" ]'

# The whole setup on a Mac without oMLX: it installs oMLX, and the summary says so.
printf '#!/bin/bash\necho "1.2.3 (Claude Code)"\n' > "$T/stubs/claude"
printf '#!/bin/bash\n[ "$3" = --stage ] && mkdir -p "$4/Locopus.app"\n' > "$T/build"; chmod +x "$T/stubs/claude" "$T/build"
Q="$T/Qwen4-35B MLX"; mkdir -p "$Q"; printf '{"model_type":"qwen4_moe"}' > "$Q/config.json"; printf x > "$Q/model.safetensors"
setup() { env QWEN4_HOME="$T/setup" QWEN4_BUILD_APPS="$T/build" QWEN4_TEST_ARCH=arm64 QWEN4_TEST_MEM_GB=32 QWEN4_TEST_CHIP="$1" QWEN4_TEST_MACOS=27.3 \
  /bin/bash "$ROOT/lib/install.sh" --json --model "$Q" --engine omlx --apps-dir "$HOME/Applications" > "$T/events" 2> "$T/setup.log"; }
touch "$T/offline"; refuse 'setup without a connection fails' setup 'Apple M1 Pro'; rm "$T/offline"
check 'and names oMLX as the reason' grep -q '"state":"failed".*"errorCode":"OMLX"' "$T/events"
check 'setup installs oMLX on an M1' setup 'Apple M1 Pro'
check 'the summary shows it as installed' grep -q '"phase":"omlx","state":"completed".*"disposition":"installed".*"version":"0.8.8"' "$T/events"
check 'and it can be removed later' grep -q '^QWEN4_INSTALLED_PROGRAMS="omlx"' "$T/setup/config.env"
check 'a second setup keeps it' eval 'setup "Apple M4" && grep -q "\"phase\":\"omlx\",\"state\":\"completed\".*\"disposition\":\"reused\"" "$T/events"'
rm -rf "$HOME/Applications"
QWEN4_INSTALLED_PROGRAMS=""; qwen4_set_config QWEN4_INSTALLED_PROGRAMS ""
mkdir -p "$HOME/Applications"; cp -R "$T/src-0.8.8/oMLX.app" "$APP"; newest 0.8.10 "$(sum 0.8.10)"
check 'updating his own copy does not make it ours' eval '"$L" update-engine omlx && [ -z "$("$L" program-list --owned)" ] && [ "$("$L" program-list)" = omlx ]'

# DFlash2 for Muse Glimmer: the packed draft in the layout oMLX reads.
M="$T/Muse"; D="$T/draft"; mkdir -p "$M" "$D"
printf '{"model_type":"muse_glimmer"}' > "$M/config.json"; printf x > "$M/model.safetensors"
/usr/bin/perl -MJSON::PP -e '
  # Two rows of 512 weights: codes, one scale and one offset per 256, and a plain tensor.
  my @t = (["a.weight_packed","U8",[2,256],pack("C*", map { $_ & 255 } 0..511)], ["a.weight_scale","F16",[2,2],pack("v*",0x3C00,0x3800,0xC000,0x2E66)],
    ["a.weight_offset","F16",[2,2],pack("v*",0xC800,0xC900,0,0x3555)], ["norm.weight","BF16",[2],pack("v*",0x3F80,0x4000)]);
  my (%h,$data); for (@t) { $h{$_->[0]}={dtype=>$_->[1],shape=>$_->[2],data_offsets=>[length($data//""),length($data//"")+length $_->[3]]}; $data.=$_->[3] }
  my $j=encode_json(\%h); open my $f,">:raw","$ARGV[0]/model.safetensors"; print $f pack("Q<",length $j),$j,$data;
  open $f,">","$ARGV[0]/config.json"; print $f q({"hidden_size":512,"quantization_config":{"x":1}});' "$D"
mkdir "$T/out-draft"; check 'the draft is rewritten' /usr/bin/perl "$ROOT/lib/omlx-draft.pl" "$D" "$T/out-draft"
/usr/bin/perl -MJSON::PP -0777 -e '
  open my $f,"<:raw","$ARGV[0]/model.safetensors"; my $s=<$f>; my $n=unpack "Q<",$s; my $h=decode_json(substr $s,8,$n); my $d=substr $s,8+$n;
  sub t { my $t=$h->{$_[0]}; substr $d,$t->{data_offsets}[0],$t->{data_offsets}[1]-$t->{data_offsets}[0] }
  sub bf { map { unpack "f<", pack "V", $_<<16 } unpack "v*", t($_[0]) }
  die "names" unless join(",",sort grep !/^__/, keys %$h) eq "a.biases,a.scales,a.weight,norm.weight";
  die "weight" unless $h->{"a.weight"}{dtype} eq "U32" && "@{$h->{q(a.weight)}{shape}}" eq "2 64" && t("a.weight") eq pack("C*", map { $_ & 255 } 0..511);
  die "scale" unless "@{$h->{q(a.scales)}{shape}}" eq "2 8" && join(" ",map { sprintf "%.3f",$_ } bf("a.scales")) eq join " ",("1.000")x4,("0.500")x4,("-2.000")x4,("0.100")x4;
  die "bias" unless join(" ",map { sprintf "%.2f",$_+0 } bf("a.biases")) =~ /^(-8\.00 ){4}(-5\.00 ){4}(-?0\.00 ){4}(0\.03 ?){4}$/;
  die "plain" unless t("norm.weight") eq pack("v*",0x3F80,0x4000); die "align" if (8+$n)%8;
  open $f,"<","$ARGV[0]/config.json"; my $c=decode_json(<$f>); die "config" if $c->{quantization_config} || $c->{quantization}{bits}!=4 || $c->{quantization}{group_size}!=64 || $c->{hidden_size}!=512;
' "$T/out-draft" && pass 'codes, scales, biases and the rest are right' || bad 'codes, scales, biases and the rest are right'

qwen4_set_config QWEN4_MODEL_PATH "$M"; qwen4_set_config QWEN4_ENGINE omlx; qwen4_load_config
check 'Muse without its draft still runs' [ "$(qwen4_omlx_mode)" = off ]
check 'the app sees that the draft is missing' eval '"$L" status --json | grep -q "\"omlxDFlash\":false"'
qwen4_family_draft_ok() { [ -s "$1/model.safetensors" ]; }  # The real check needs the real 1.9 GB file.
QWEN4_MUSE_DRAFT_DIR="$D"
check 'Muse runs with DFlash2' eval '[ "$(qwen4_omlx_mode)" = dflash2 ] && [ "$(qwen4_omlx_speculation)" = dflash2,jobs1,ramauto ]'
guard() { QWEN4_TEST_MEM_GB="$1" QWEN4_MEMORY_LIMIT_GB="$2" qwen4_omlx_guard; }
check 'Muse gets a fixed limit on 32 and 36 GB Macs only' [ "$(guard 32 ""),$(guard 36 ""),$(guard 48 ""),$(guard 64 ""),$(guard 512 "")" = 24,24,,, ]
check 'a limit set by hand wins' [ "$(guard 32 20),$(guard 64 40)" = 20,40 ]
check 'other models keep the limit of oMLX' [ -z "$(QWEN4_MODEL_PATH="$Q"; guard 32 "")" ]
draft="$(qwen4_omlx_draft)"
check 'the copy is made once' eval '[ -s "$draft/model.safetensors" ] && i="$(stat -f %i "$draft/model.safetensors")" && [ "$(qwen4_omlx_draft)" = "$draft" ] && [ "$(stat -f %i "$draft/model.safetensors")" = "$i" ] && [ "$(ls "$QWEN4_HOME/omlx" | wc -l)" -eq 1 ]'
qwen4_omlx_prepare "$T/profile" dflash2 "$draft"
check 'oMLX is told to use it' /usr/bin/perl -MJSON::PP -0777 -e 'open my $f,"<",$ARGV[0]; my ($m)=values %{decode_json(<$f>)->{models}}; exit !($m->{dflash_enabled} && !$m->{mtp_enabled} && $m->{dflash_draft_model} eq $ARGV[1])' "$T/profile/model_settings.json" "$draft"
rm -rf "$draft"; printf broken > "$D/model.safetensors"
refuse 'a broken draft is refused' qwen4_omlx_draft; check 'nothing is left of it' [ -z "$(ls -A "$QWEN4_HOME/omlx")" ]
exit $FAILED
