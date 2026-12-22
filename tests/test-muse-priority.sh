#!/bin/bash
# Muse Glimmer family, its draft and projectors, the Splash version gate, engine priority and removal reasons.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# The same Mac in every run, whatever the real one is.
export QWEN4_TEST_ARCH=arm64 QWEN4_TEST_CHIP='Apple M4' QWEN4_TEST_MEM_GB=32
T="$ROOT/.work/test-muse"
rm -rf "$T"; mkdir -p "$T/stubs" "$T/runtime" "$T/logs" "$T/tmp"
export LOCOPUS_LANGUAGE=en TMPDIR="$T/tmp"
export QWEN4_ROOT="$ROOT" QWEN4_HOME="$T/runtime" QWEN4_LOG_DIR="$T/logs"
export QWEN4_TEST_PATH="$T/stubs:/usr/bin:/bin:/usr/sbin:/sbin"
fail=0
pass() { printf 'PASS  %s\n' "$1"; }
bad() { printf 'FAIL  %s\n' "$1"; fail=1; }
check() { local name="$1"; shift; if "$@"; then pass "$name"; else bad "$name"; fi; }

# A GGUF header: version 3, no tensors, string keys, a string array and a u32.
gguf() {
  /usr/bin/perl -e '
    my $file = shift;
    my @kv;
    while (@ARGV) { my ($k, $v) = splice @ARGV, 0, 2; push @kv, [$k, $v] }
    open my $fh, ">:raw", $file or die;
    sub str { pack("Q<", length $_[0]) . $_[0] }
    print $fh "GGUF", pack("V", 3), pack("Q<", 0), pack("Q<", scalar(@kv) + 2);
    print $fh str("tokenizer.ggml.tokens"), pack("V", 9), pack("V", 8), pack("Q<", 3), str("a"), str("bb"), str("ccc");
    print $fh str("general.alignment"), pack("V", 4), pack("V", 32);
    print $fh str($_->[0]), pack("V", 8), str($_->[1]) for @kv;
  ' "$@"
}

. "$ROOT/lib/common.sh"
. "$ROOT/lib/draft.sh"
. "$ROOT/lib/server.sh"
qwen4_load_config

mkdir -p "$T/muse" "$T/qwen" "$T/mlx-muse" "$T/mlx-qwen"
gguf "$T/muse/Some-Model-Q4_K_M.gguf" general.architecture muse-glimmer
gguf "$T/qwen/Qwen4-35B-A3B-Q4_K_M.gguf" general.architecture qwen4exp
printf GGUF > "$T/muse/Muse-Glimmer-1.5-30B-UD-Q4_K_XL.gguf"
printf '{"model_type":"muse_glimmer","text_config":{"model_type":"muse_glimmer_text"}}' > "$T/mlx-muse/config.json"
printf '{"model_type":"qwen4_moe"}' > "$T/mlx-qwen/config.json"
check 'GGUF architecture muse-glimmer is Muse' [ "$(qwen4_model_family "$T/muse/Some-Model-Q4_K_M.gguf")" = muse ]
check 'GGUF architecture qwen4exp is Qwen4' [ "$(qwen4_model_family "$T/qwen/Qwen4-35B-A3B-Q4_K_M.gguf")" = qwen4 ]
check 'unreadable header falls back to the Muse name' [ "$(qwen4_model_family "$T/muse/Muse-Glimmer-1.5-30B-UD-Q4_K_XL.gguf")" = muse ]
check 'a disconnected Muse file is Muse by name' [ "$(qwen4_model_family "/Volumes/Gone $$/Muse-Glimmer-1.5-30B-Uncensored-Q4_K_M.gguf")" = muse ]
check 'MLX model_type muse_glimmer is Muse' [ "$(qwen4_model_family "$T/mlx-muse")" = muse ]
check 'MLX qwen4_moe is Qwen4' [ "$(qwen4_model_family "$T/mlx-qwen")" = qwen4 ]
check 'the tokenizer array is skipped' [ "$(qwen4_gguf_string "$T/muse/Some-Model-Q4_K_M.gguf" general.architecture)" = muse-glimmer ]

# Projectors: Splash reads muse-glimmer-1.5, llama.cpp 1.2.0 reads muse-glimmer, Qwen4 never a Muse one.
gguf "$T/muse/mmproj-Qwen4-35B-A3B-F16.gguf" general.architecture clip clip.projector_type qwen3vl_merger
gguf "$T/muse/mmproj-Muse-Glimmer-1.5-30B-BF16.gguf" general.architecture clip clip.projector_type muse-glimmer-1.5
gguf "$T/muse/mmproj-muse-old-F16.gguf" general.architecture clip clip.vision.projector_type muse-glimmer
gguf "$T/qwen/mmproj-Muse-Glimmer-1.5-30B-BF16.gguf" general.architecture clip clip.projector_type muse-glimmer-1.5
gguf "$T/qwen/mmproj-Qwen4-35B-A3B-F16.gguf" general.architecture clip clip.projector_type qwen3vl_merger
QWEN4_MMPROJ_PATH=""
QWEN4_MODEL_PATH="$T/muse/Some-Model-Q4_K_M.gguf" QWEN4_ENGINE=splash
check 'Splash + Muse picks the muse-glimmer-1.5 projector' [ "$(qwen4_projector_path)" = "$T/muse/mmproj-Muse-Glimmer-1.5-30B-BF16.gguf" ]
QWEN4_ENGINE=llama
# llama.cpp in a Homebrew folder: the command is a link, the library lists the projector types.
mkdir -p "$T/keg/bin" "$T/keg/lib"; printf '#!/bin/bash\n' > "$T/keg/bin/llama-server"; chmod +x "$T/keg/bin/llama-server"
ln -s "$T/keg/bin/llama-server" "$T/stubs/llama-server"
reads() { printf 'qwen3vl_merger\0%s\0' "$@" > "$T/keg/lib/libmtmd.dylib"; }
reads muse-glimmer inkling2v
check 'llama.cpp 1.2.0 + Muse picks the muse-glimmer projector' [ "$(PATH="$T/stubs:$PATH" qwen4_projector_path)" = "$T/muse/mmproj-muse-old-F16.gguf" ]
check 'and Muse 1.5 pictures are reported as unread' eval 'PATH="$T/stubs:$PATH" qwen4_projector_unread'
reads muse-glimmer muse-glimmer-1x5
check 'a similar name is not enough' eval 'PATH="$T/stubs:$PATH" qwen4_projector_unread'
reads muse-glimmer muse-glimmer-1.5
check 'a newer llama.cpp picks the muse-glimmer-1.5 projector' [ "$(PATH="$T/stubs:$PATH" qwen4_projector_path)" = "$T/muse/mmproj-Muse-Glimmer-1.5-30B-BF16.gguf" ]
check 'and nothing is reported' eval '! PATH="$T/stubs:$PATH" qwen4_projector_unread'
reads muse-glimmer inkling2v
QWEN4_MODEL_PATH="$T/qwen/Qwen4-35B-A3B-Q4_K_M.gguf" QWEN4_ENGINE=splash
check 'Splash + Qwen4 skips a Muse projector' [ "$(qwen4_projector_path)" = "$T/qwen/mmproj-Qwen4-35B-A3B-F16.gguf" ]
rm "$T/muse/mmproj-Muse-Glimmer-1.5-30B-BF16.gguf" "$T/muse/mmproj-muse-old-F16.gguf"
QWEN4_MODEL_PATH="$T/muse/Some-Model-Q4_K_M.gguf"
check 'a Qwen4 projector beside Muse is not used' [ -z "$(qwen4_projector_path)" ]
args="$(qwen4_serve_args)"
check 'Splash serves Muse text only without its projector' grep -qx -- --language-only <<< "$args"

# The Muse draft: sizes for status, hashes for setup; it is the active draft for Muse only.
# Sparse files of the right sizes stand in for the family draft of the configured model.
fake_draft() {
  mkdir -p "$1"
  while read -r hash size name; do
    if [ "$size" -gt 1048576 ]; then dd if=/dev/zero of="$1/$name" bs=1 count=0 seek="$size" 2>/dev/null
    else head -c "$size" /dev/zero > "$1/$name"; fi
  done < <(qwen4_family_draft_manifest)
}
draft="$T/muse/Muse-Glimmer-1.5-30B-INT4-assistant"
fake_draft "$draft"
check 'draft sizes pass the quick check' qwen4_family_draft_ok "$draft"
if qwen4_family_draft_ok "$draft" full; then bad 'wrong bytes fail the full check'; else pass 'wrong bytes fail the full check'; fi
QWEN4_MUSE_DRAFT_DIR=""
check 'the Muse draft is found beside the model' [ "$(qwen4_active_draft_dir)" = "$draft" ]
args="$(qwen4_serve_args)"
check 'Splash gets the Muse draft' grep -qxF -- "$draft" <<< "$args"

# Names: Muse Glimmer is shown and served as itself, a customized API name stays, sessions follow the running model.
check 'Splash serves Muse as local/muse-glimmer' grep -qx -- local/muse-glimmer <<< "$args"
check 'Muse is named Muse Glimmer' [ "$(qwen4_family_name)" = 'Muse Glimmer' ]
QWEN4_MODEL_ID=me/custom
check 'a customized API name is kept for Muse' [ "$(qwen4_model_id)" = me/custom ]
QWEN4_MODEL_ID=local/qwen4
QWEN4_MODEL_PATH="$T/qwen/Qwen4-35B-A3B-Q4_K_M.gguf"
check 'Qwen4 keeps local/qwen4' [ "$(qwen4_model_id)" = local/qwen4 ]
check 'Qwen4 is named Qwen4' [ "$(qwen4_family_name)" = Qwen4 ]
printf '%s' "$T/muse/Some-Model-Q4_K_M.gguf" > "$QWEN4_HOME/server.model"
check 'a running Muse names the status' [ "$(qwen4_family_name)" = 'Muse Glimmer' ]
printf '#!/bin/bash\n[ "$1" = --help ] || printf "%%s %%s\\n" "$ANTHROPIC_MODEL" "$*"\n' > "$T/stubs/claude"; chmod +x "$T/stubs/claude"
session="$(. "$ROOT/lib/session.sh"; PATH="$T/stubs:$PATH" QWEN4_API_KEY=test QWEN4_PERMISSION_MODE=inherit qwen4_run_claude 4096)"
check 'Claude Code asks the running Muse by its name' grep -q '^local/muse-glimmer --model local/muse-glimmer ' <<< "$session"
rm "$T/stubs/claude" "$QWEN4_HOME/server.model"
# Auto mode is on only when it was chosen; a missing, empty or broken settings file is not a choice.
auto() { (. "$ROOT/lib/session.sh"; QWEN4_CLAUDE_CONFIG_DIR="$T/cfg"; if qwen4_wants_auto "$1"; then printf on; else printf off; fi); }
mkdir -p "$T/cfg"; rm -f "$T/cfg/settings.json"
check 'auto mode is off without a settings file' [ "$(auto inherit) $(auto auto) $(auto plan) $(auto default)" = 'off on off off' ]
for value in '' broken '[]' '{"permissions":[]}' '{"permissions":{"defaultMode":"plan"}}'; do
  printf '%s' "$value" > "$T/cfg/settings.json"
  check "auto mode is off with: ${value:-an empty file}" [ "$(auto inherit)" = off ]
done
printf '{"permissions":{"defaultMode":"auto"}}' > "$T/cfg/settings.json"
check 'auto mode stays where the profile asks for it' [ "$(auto inherit) $(auto plan)" = 'on off' ]
# A text-only model answers a picture itself; the engine would fail on this and every later message.
printf '#!/bin/bash\n[ "$1" = --help ] || printf "%%s\\n" "$@"\n' > "$T/stubs/claude"; chmod +x "$T/stubs/claude"
printf '%s' "$T/muse/Some-Model-Q4_K_M.gguf" > "$QWEN4_HOME/server.model"
start_claude() { (. "$ROOT/lib/session.sh"; PATH="$T/stubs:$PATH" QWEN4_MODEL_PATH="$T/muse/Some-Model-Q4_K_M.gguf" QWEN4_ENGINE=llama QWEN4_API_KEY=test QWEN4_PERMISSION_MODE=inherit qwen4_run_claude 4096); }
: > "$QWEN4_PROJECTORFILE"
start_claude > "$T/args"
hook() { sed -n '/^--settings$/{n;p;}' "$T/args" | /usr/bin/perl -MJSON::PP -0777 -ne 'print decode_json($_)->{hooks}{$ARGV[0] // "UserPromptSubmit"}[0]{hooks}[0]{command}' 2>/dev/null; }
command="$(hook)"
answer() { printf '%s' "$1" | /bin/bash -c "$command"; }
check 'a message with a picture is stopped with the reason' grep -q '"decision":"block".*choose Splash\|choose Splash.*"decision":"block"' <<< "$(answer '{"hook_event_name":"UserPromptSubmit","prompt":"look [Image #1]"}')"
check 'auto mode stays off beside the picture rule' grep -q '"disableAutoMode":"disable"' "$T/args"
check 'other messages pass' [ -z "$(answer '{"hook_event_name":"UserPromptSubmit","prompt":"What is an [Image]?"}')" ]
check 'reading a picture file is refused' grep -q '"permissionDecision":"deny"' <<< "$(answer '{"hook_event_name":"PreToolUse","tool_name":"Read","tool_input":{"file_path":"/a/B.PNG"}}')"
check 'reading other files passes' [ -z "$(answer '{"hook_event_name":"PreToolUse","tool_name":"Read","tool_input":{"file_path":"/a/png.txt"}}')" ]
printf '%s' "$T/x/mmproj.gguf" > "$QWEN4_PROJECTORFILE"
check 'a model with a projector gets no such rule' eval '! start_claude | grep -q hooks'
rm "$T/stubs/claude" "$QWEN4_HOME/server.model" "$QWEN4_PROJECTORFILE"

# llama.cpp memory: a larger reserve on 32 and 36 GB Macs, a small work buffer for Inkling there.
llama() { (export QWEN4_TEST_MEM_GB="$1"; QWEN4_MEMORY_LIMIT_GB="$2" QWEN4_MODEL_PATH="$3" QWEN4_ENGINE=llama; qwen4_llama_args "" | tr '\n' ' '); }
gguf "$T/muse/Some-Inkling.gguf" general.architecture inkling2_loop
check 'Muse on 32 GB keeps 2 GB of GPU memory free' eval 'llama 32 "" "$T/muse/Some-Model-Q4_K_M.gguf" | grep -q -- "--fit-target 2048 " && ! llama 32 "" "$T/muse/Some-Model-Q4_K_M.gguf" | grep -q ubatch'
check 'Inkling on 36 GB gets a small work buffer' eval 'llama 36 "" "$T/muse/Some-Inkling.gguf" | grep -q -- "--fit-target 2048 --ubatch-size 64 "'
check 'larger Macs keep the defaults of llama.cpp' eval '! llama 48 "" "$T/muse/Some-Inkling.gguf" | grep -q -- "fit-target\|ubatch"'
check 'a limit set by hand still counts' eval 'llama 64 12 "$T/muse/Some-Inkling.gguf" | grep -q -- "--fit-target [0-9]"'
rm "$T/muse/Some-Inkling.gguf" "$T/stubs/llama-server"

# llama.cpp answers "ready" after running out of GPU memory: the start must fail with the reason.
broken="$( (qwen4_server_state() { echo ready; }; qwen4_running_engine() { echo llama; }; qwen4_server_stop() { echo stopped-it; }
  qwen4_server_log_tail() { printf 'error: Insufficient Memory (00000008)\nbackend is in error state from a previous command buffer failure\n'; }
  qwen4_server_wait) 2>&1; echo "rc=$?")"
check 'a broken llama.cpp is not reported as ready' eval 'grep -q "ran out of memory" <<< "$broken" && ! grep -q "rc=0" <<< "$broken"'
check 'Qwen4 keeps its own draft' [ "$(qwen4_active_draft_dir)" = "$QWEN4_DRAFT_DIR" ]
QWEN4_FILE_RECORDS="1:$(printf %064d 0) $draft"
check 'uninstall owns the Muse draft folder' grep -qF "|$draft" <<< "$(qwen4_owned_files)"

# Inkling 2: its own family, draft, projector and name; never the Qwen4 draft or projector.
mkdir -p "$T/inkling" "$T/mlx-inkling"
gguf "$T/inkling/Some-Inkling.gguf" general.architecture inkling2_loop
printf '{"model_type":"inkling2_loop","text_config":{"model_type":"inkling2_loop_text"}}' > "$T/mlx-inkling/config.json"
check 'GGUF architecture inkling2_loop is Inkling' [ "$(qwen4_model_family "$T/inkling/Some-Inkling.gguf")" = inkling ]
check 'MLX model_type inkling2_loop is Inkling' [ "$(qwen4_model_family "$T/mlx-inkling")" = inkling ]
check 'a disconnected Inkling file is Inkling by name' [ "$(qwen4_model_family "/Volumes/Gone $$/Inkling-2-Mini-UD-Q4_K_XL.gguf")" = inkling ]
gguf "$T/inkling/mmproj-Qwen4-35B-A3B-F16.gguf" general.architecture clip clip.projector_type qwen3vl_merger
QWEN4_MODEL_PATH="$T/inkling/Some-Inkling.gguf" QWEN4_ENGINE=splash QWEN4_MMPROJ_PATH="$T/inkling/mmproj-Qwen4-35B-A3B-F16.gguf"
check 'a Qwen4 projector beside Inkling is not used' [ -z "$(qwen4_projector_path)" ]
gguf "$T/inkling/mmproj-F16.gguf" general.architecture clip clip.vision.projector_type inkling2v
check 'Splash + Inkling picks the inkling2v projector' [ "$(qwen4_projector_path)" = "$T/inkling/mmproj-F16.gguf" ]
check 'llama.cpp + Inkling picks it too' [ "$(QWEN4_ENGINE=llama qwen4_projector_path)" = "$T/inkling/mmproj-F16.gguf" ]
idraft="$T/inkling/Inkling-2-Mini-DFlash2"
fake_draft "$idraft"
QWEN4_INKLING_DRAFT_DIR=""
check 'the Inkling draft is found beside the model' [ "$(qwen4_active_draft_dir)" = "$idraft" ]
args="$(qwen4_serve_args)"
check 'Splash gets the Inkling draft, not the Qwen4 one' grep -qxF -- "$idraft" <<< "$args"
check 'Splash serves Inkling as local/inkling-2' grep -qx -- local/inkling-2 <<< "$args"
check 'Inkling is named Inkling 2' [ "$(qwen4_family_name)" = 'Inkling 2' ]
check 'a verified Inkling draft elsewhere is found' [ "$(QWEN4_TEST_SEARCH_ROOTS="$T" qwen4_find_family_draft)" = "$idraft" ]
QWEN4_MODEL_PATH="$T/qwen/Qwen4-35B-A3B-Q4_K_M.gguf" QWEN4_MMPROJ_PATH=""
gguf "$T/qwen/mmproj-Inkling-2-Mini-F16.gguf" general.architecture clip clip.vision.projector_type inkling2v
check 'Splash + Qwen4 skips an Inkling projector' [ "$(qwen4_projector_path)" = "$T/qwen/mmproj-Qwen4-35B-A3B-F16.gguf" ]

# A model Locopus does not know: its own name, no Qwen4 draft, llama.cpp or oMLX instead of Splash.
mkdir -p "$T/other/Gemma 4 27B" "$T/other-home"
O="$T/other/Gemma-4-27B-it-Q4_K_M-00001-of-00003.gguf"; gguf "$O" general.architecture gemma4
printf '{"model_type":"gemma4"}' > "$T/other/Gemma 4 27B/config.json"; printf x > "$T/other/Gemma 4 27B/model.safetensors"
QWEN4_MODEL_PATH="$O" QWEN4_MMPROJ_PATH=""
check 'an unknown model goes by its file name' [ "$(qwen4_family_name "$O")" = Gemma-4-27B-it-Q4_K_M ]
check 'a folder of the Hugging Face cache too' [ "$(qwen4_family_name "$T/hub/models--mlx-community--gemma-4-27b-it-4bit/snapshots/0a1b2c3d4e5f")" = gemma-4-27b-it-4bit ]
check 'and has its own API name' [ "$(qwen4_model_id)" = local/gemma-4-27b-it-q4_k_m ]
check 'odd characters are left out of the API name' eval '[[ "$(qwen4_model_id "$T/other/Модель (new).gguf")" =~ ^local/[a-z0-9._-]+$ ]]'
check 'a Qwen4 file renamed by hand is still Qwen4' eval 'gguf "$T/other/mine.gguf" general.architecture qwen4exp && [ "$(qwen4_family_name "$T/other/mine.gguf")" = Qwen4 ]'
if qwen4_splash_fits; then bad 'Splash is not offered for it'; else pass 'Splash is not offered for it'; fi
check 'a model on a disconnected drive is not judged' qwen4_splash_fits "/Volumes/Gone $$/Gemma.gguf"
other() { env HOME="$T/other-home" QWEN4_HOME="$T/other-data" QWEN4_TEST_CHIP='Apple M4' QWEN4_TEST_ARCH=arm64 QWEN4_TEST_MEM_GB=32 "$ROOT/bin/locopus" "$@"; }
gguf "$T/other/Gemma-4-27B-it-Q4_K_M.gguf" general.architecture gemma4
other model "$T/other/Gemma-4-27B-it-Q4_K_M.gguf" > "$T/tmp/other" 2>&1 || cat "$T/tmp/other"
status="$(other status --json)" || :
check 'choosing it selects llama.cpp' grep -q '"engine":"llama"' <<< "$status"
check 'the app gets its name and no Splash' eval 'grep -q "\"family\":\"Gemma-4-27B-it-Q4_K_M\"" <<< "$status" && grep -q "\"splashModel\":false" <<< "$status"'
if other engine splash > "$T/tmp/other" 2>&1; then bad 'Splash is refused'; else check 'Splash is refused with the reason' grep -q 'no DFlash2 for this model' "$T/tmp/other"; fi
other model "$T/other/Gemma 4 27B" > "$T/tmp/other" 2>&1 || :
check 'an MLX one selects oMLX, its folder gives the name' eval 'status="$(other status --json)"; grep -q "\"engine\":\"omlx\"" <<< "$status" && grep -q "\"family\":\"Gemma 4 27B\"" <<< "$status"'

# Changing the model finds a draft in a neighbouring folder of the same drive.
N="$T/drive"; mkdir -p "$N/Muse MLX" "$N/Muse GGUF" "$N/Other" "$N/Qwen GGUF"
printf '{"model_type":"muse_glimmer"}' > "$N/Muse MLX/config.json"; printf x > "$N/Muse MLX/model.safetensors"
gguf "$N/Muse GGUF/Muse-Glimmer-1.5-30B-Q4_K_M.gguf" general.architecture muse-glimmer
gguf "$N/Qwen GGUF/Qwen4-35B-A3B-Q4_K_M.gguf" general.architecture qwen4exp
QWEN4_MODEL_PATH="$N/Muse MLX"; fake_draft "$N/Other/Muse-Glimmer-1.5-30B-INT4-assistant"
export HOME="$T/clean-home"; mkdir -p "$HOME"
: > "$QWEN4_HOME/config.env"
draft_field() { "$ROOT/bin/locopus" status --json | grep -o '"draft":[a-z]*'; }
for model in "$N/Muse MLX" "$N/Muse GGUF/Muse-Glimmer-1.5-30B-Q4_K_M.gguf"; do
  qwen4_set_config QWEN4_MUSE_DRAFT_DIR ""
  "$ROOT/bin/locopus" select-model "$model" > /dev/null
  check "the draft is found for ${model##*/}" grep -qxF "QWEN4_MUSE_DRAFT_DIR=\"$N/Other/Muse-Glimmer-1.5-30B-INT4-assistant\"" "$QWEN4_HOME/config.env"
  check "the app shows it for ${model##*/}" [ "$(draft_field)" = '"draft":true' ]
done
mkdir -p "$N/Other/Qwen4-35B-A3B-DFlash2"; printf '{}' > "$N/Other/Qwen4-35B-A3B-DFlash2/config.json"
dd if=/dev/zero of="$N/Other/Qwen4-35B-A3B-DFlash2/model.safetensors" bs=1 count=0 seek="$QWEN4_DRAFT_RADIXARK_WEIGHTS_SIZE" 2>/dev/null
"$ROOT/bin/locopus" select-model "$N/Muse MLX" > /dev/null
check 'choosing Muse leaves the Qwen4 draft alone' bash -c '! grep -q "^QWEN4_DRAFT_DIR=.*Other" "$1"' _ "$QWEN4_HOME/config.env"
"$ROOT/bin/locopus" select-model "$N/Qwen GGUF/Qwen4-35B-A3B-Q4_K_M.gguf" > /dev/null
check 'the Qwen4 draft is found too' grep -qxF "QWEN4_DRAFT_DIR=\"$N/Other/Qwen4-35B-A3B-DFlash2\"" "$QWEN4_HOME/config.env"
"$ROOT/bin/locopus" select-model "$N/Muse MLX" > /dev/null
check 'returning to Muse keeps its draft' [ "$(draft_field)" = '"draft":true' ]
rm -rf "$N"; : > "$QWEN4_HOME/config.env"

# Splash version gate for the INT4 assistant.
for version in 1.9.0 1.9.1 1.10.0; do
  printf '#!/bin/bash\necho "Splash %s"\n' "$version" > "$T/stubs/splash"; chmod +x "$T/stubs/splash"
  if qwen4_splash_at_least 1.9.1; then got=yes; else got=no; fi
  case "$version" in 1.9.0) want=no ;; *) want=yes ;; esac
  check "Splash $version meets 1.9.1: $want" [ "$got" = "$want" ]
done
rm "$T/stubs/splash"

# Priority: the setting, the status field and the role the wrapper gives the engine.
"$ROOT/bin/locopus" priority high > /dev/null
check 'priority high is saved' grep -qx 'QWEN4_HIGH_PRIORITY="1"' "$QWEN4_HOME/config.env"
check 'priority reads back' [ "$("$ROOT/bin/locopus" priority)" = high ]
"$ROOT/bin/locopus" priority normal > /dev/null
check 'priority normal clears it' [ "$("$ROOT/bin/locopus" priority)" = normal ]
check 'an unknown priority is refused' bash -c '! "$1" priority turbo 2>/dev/null' _ "$ROOT/bin/locopus"
qwen4_set_config QWEN4_MODEL_PATH "$T/muse/Some-Model-Q4_K_M.gguf"
check 'the app status names Muse Glimmer' grep -qF '"family":"Muse Glimmer"' <<< "$("$ROOT/bin/locopus" status --json)"
role() { /usr/bin/perl -e 'print getpriority(6, $ARGV[0])' "$1"; }
# Some virtual Macs refuse the role: there the engine must still run, at the normal priority.
allowed=1
/usr/bin/perl -e 'setpriority(6, 0, 1) or exit 1' 2>/dev/null || { allowed=""; printf 'SKIP  this Mac refuses the high engine priority\n'; }
for setting in 1 ""; do
  rm -f "$T/pid" "$T/exit"
  LOCOPUS_HIGH_PRIORITY="$setting" /bin/bash "$ROOT/lib/serve-wrapper.sh" "$T/pid" "$T/exit" /bin/sleep 5 &
  wrapper=$!
  for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$T/pid" ] && break; sleep 0.1; done
  sleep 0.3
  engine="$(cat "$T/pid")"
  want=0; [ -z "$setting" ] || [ -z "$allowed" ] || want=1
  check "the engine runs with role $want" [ "$(role "$engine")" = "$want" ]
  kill "$engine" 2>/dev/null || :; wait "$wrapper" 2>/dev/null || :
done

# Splash runs its native engine as a child process: it must get the role too, and lose it with the switch.
if [ -n "$allowed" ]; then
printf '#!/bin/bash\n/bin/sleep 30 & echo $! > "%s"; wait\n' "$T/native" > "$T/stubs/supervisor"; chmod +x "$T/stubs/supervisor"
rm -f "$T/pid" "$T/exit"
LOCOPUS_HIGH_PRIORITY=1 /bin/bash "$ROOT/lib/serve-wrapper.sh" "$T/pid" "$T/exit" "$T/stubs/supervisor" &
wrapper=$!
for _ in $(seq 80); do [ -s "$T/native" ] && [ "$(role "$(cat "$T/native")")" = 1 ] && break; sleep 0.1; done
native="$(cat "$T/native")"; engine="$(cat "$T/pid")"
check 'the native Splash engine gets the role' [ "$(role "$native")" = 1 ]
keeper="$(pgrep -P "$wrapper" perl)"
kill "$engine" "$native" 2>/dev/null || :; wait "$wrapper" 2>/dev/null || :
sleep 0.2
check 'nothing keeps running after the engine' bash -c '[ -n "$1" ] && ! kill -0 "$1" 2>/dev/null' _ "$keeper"
fi

# The MTP probe of an MLX folder is reused until one of its files changes.
mkdir -p "$T/mlx-mtp"; printf '{"weight_map":{"model.layers.0.w":"a.safetensors"}}' > "$T/mlx-mtp/model.safetensors.index.json"
printf x > "$T/mlx-mtp/a.safetensors"
QWEN4_MODEL_PATH="$T/mlx-mtp"
check 'an MLX model without MTP weights' [ "$(qwen4_mtp_kind)" = none ]
check 'the MLX result is cached' grep -q '|1$' "$QWEN4_HOME/mtp-gguf-v3.cache"
( qwen4_probe_mlx_mtp() { return 2; }; [ "$(qwen4_mtp_kind)" = none ] ) && pass 'unchanged files reuse the result' || bad 'unchanged files reuse the result'
printf '{"weight_map":{"mtp.layers.0.w":"b.safetensors"}}' > "$T/mlx-mtp/model.safetensors.index.json"
check 'a missing MTP shard is unknown' [ "$(qwen4_mtp_kind)" = unknown ]
printf x > "$T/mlx-mtp/b.safetensors"
check 'a new MTP shard is seen at once' [ "$(qwen4_mtp_kind)" = mlx ]

# A client file whose PID now belongs to another program does not hold the engine.
. "$ROOT/lib/session.sh"
mkdir -p "$QWEN4_HOME/clients"; sleep 20 & stranger=$!
bash -c 'exec -a "locopus claude" sleep 20' & client=$!
sleep 0.3; : > "$QWEN4_HOME/clients/$stranger"; : > "$QWEN4_HOME/clients/$client"
check 'only Locopus clients count' [ "$(qwen4_clients_count)" = 1 ]
check 'the stale client file is removed' [ ! -e "$QWEN4_HOME/clients/$stranger" ]
kill "$stranger" "$client"; wait "$stranger" "$client" 2>/dev/null || :; rm -f "$QWEN4_HOME"/clients/*

# A refused program removal says why.
printf '#!/bin/bash\n[ "$1" = -x ] && [ "$2" = splash ]\n' > "$T/stubs/pgrep"; chmod +x "$T/stubs/pgrep"
. "$ROOT/lib/optional-programs.sh"
locopus_programs() { echo splash; }
if locopus_check_programs splash; then bad 'a running Splash is refused'; else pass 'a running Splash is refused'; fi
check 'the refusal names Splash' [ "$LOCOPUS_PROGRAM_ERROR" = 'Splash is running. Quit it and retry.' ]
# Claude Code inside another app is a separate copy: only the command Locopus would trash blocks removal.
mkdir -p "$T/home/.local/bin" "$T/home/.local/share/claude/versions" "$T/other"
printf '#include <unistd.h>\nint main(void) { sleep(30); return 0; }\n' | TMPDIR="$T" cc -x c -o "$T/other/claude" -
cp "$T/other/claude" "$T/home/.local/share/claude/versions/9.9.9"
ln -s "$T/home/.local/share/claude/versions/9.9.9" "$T/home/.local/bin/claude"
printf '#!/bin/bash\nexit 0\n' > "$T/stubs/trash"; chmod +x "$T/stubs/trash"
claude_check() { (HOME="$T/home" PATH="$T/stubs:$PATH"; locopus_programs() { echo claude; }; locopus_check_programs claude || echo "$LOCOPUS_PROGRAM_ERROR"); }
"$T/other/claude" & other=$!
check 'Claude Code in another app does not block removal' [ -z "$(claude_check)" ]
"$T/home/.local/bin/claude" & own=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do [ -n "$(/usr/sbin/lsof -t -- "$T/home/.local/share/claude/versions/9.9.9")" ] && break; sleep 0.1; done
check 'the Claude Code that would be trashed blocks removal' [ "$(claude_check)" = 'Claude Code is running. Quit it and retry.' ]
kill "$other" "$own"; wait "$other" "$own" 2>/dev/null || :
event="$(LOCOPUS_EVENTS=jsonl; . "$ROOT/lib/events.sh"; locopus_event uninstall 1 2 remove failed remove.error PROGRAMS detail "$LOCOPUS_PROGRAM_ERROR")"
check 'the failure event carries the reason' grep -qF '"params":{"detail":"Splash is running. Quit it and retry."}' <<< "$event"

[ "$fail" = 0 ] && echo 'OK: Muse Glimmer draft and projectors, Splash version gate, engine priority, removal reasons'
exit "$fail"
