# Native installer protocol. Descriptor 3 carries only JSON lines.
. "$QWEN4_ROOT/lib/events.sh"
QWEN4I_PHASES=(setup mac brew splash llama claude model location draft config icons dock launch)
QWEN4I_ERROR=""
QWEN4I_JSON=0
OPT_ENGINE=""

qwen4i_event() {
  [ "$QWEN4I_JSON" = 1 ] || return 0
  local n="$QWEN4I_STEP" phase="${QWEN4I_PHASES[$QWEN4I_STEP]}" state="$1" code="$2"
  shift 2
  [ "$n" -gt 0 ] || n=1
  locopus_event install "$n" "$QWEN4I_STEPS" "$phase" "$state" "install.$phase" "$code" "$@" >&3 || exit 65
}

qwen4i_complete_step() {
  [ "$QWEN4I_JSON" = 1 ] && [ "$QWEN4I_STEP" -gt 0 ] || return 0
  local disposition=reused
  case " $QWEN4I_NEW_PROGRAMS " in *" ${QWEN4I_PHASES[$QWEN4I_STEP]} "*) disposition=installed ;; esac
  case "$QWEN4I_STEP" in
    2) if [ "$OPT_ENGINE" = omlx ] || ! command -v brew >/dev/null; then qwen4i_event skipped ""; return; fi ;;
    3) if [ "$OPT_ENGINE" = omlx ]; then
         qwen4i_event completed "" disposition "$disposition" version "$QWEN4I_OMLX_VER"; return
       fi
       if [ "$OPT_ENGINE" != splash ]; then qwen4i_event skipped ""; return; fi
       qwen4i_event completed "" disposition "$disposition" version "$QWEN4I_SPLASH_VER"; return ;;
    4) if ! qwen4_is_llama "$OPT_ENGINE"; then qwen4i_event skipped ""; return; fi
       qwen4i_event completed "" disposition "$disposition" version "$QWEN4I_LLAMA_VER"; return ;;
    5) qwen4i_event completed "" disposition "$disposition" version "$QWEN4I_CLAUDE_VER"; return ;;
    8) if ! qwen4i_wants_draft; then qwen4i_event skipped ""; return; fi ;;
    10) [ -d "$QWEN4I_APP_STAGE/$LOCOPUS_NAME.app" ] || [ -d "$QWEN4I_APPS_DIR/$LOCOPUS_NAME.app" ] || exit 1 ;;
    11|12) qwen4i_event skipped ""; return ;;
  esac
  qwen4i_event completed ""
}

qwen4i_gui_begin() {
  QWEN4I_JSON=1; LOCOPUS_EVENTS=jsonl
  exec 3>&1 1>&2 </dev/null
}

# Validation and discovery never save the model or run dependency checks.
qwen4i_describe_model() {
  local path format=gguf mtp=false bytes=0 kind configured=false network=false
  path="$(qwen4_validate_model "$1" 2>/dev/null)" || return 1
  local QWEN4_MTP_PATH="$QWEN4_MTP_PATH"
  if [ "$path" -ef "$QWEN4_MODEL_PATH" ]; then configured=true
  elif [ -n "$QWEN4_MODEL_PATH" ]; then QWEN4_MTP_PATH=""; fi
  qwen4i_is_network "$path" && network=true
  local QWEN4_MODEL_PATH="$path"
  bytes="$(qwen4i_model_bytes "$path")"
  [ ! -d "$path" ] || format=mlx
  kind="$(qwen4_mtp_kind)"
  case "$kind" in embedded|external) mtp=true ;; esac
  local encoded trusted=false dflash=""
  qwen4_omlx_trusted && trusted=true
  [ "$format" = mlx ] && [ "$(qwen4_model_family)" = muse ] && dflash=',"omlxDFlash":true'
  qwen4_splash_fits || dflash=',"splashModel":false'
  encoded="$(_locopus_json_string "$path")" || return 1
  printf '{"path":%s,"format":"%s","bytes":%s,"mtp":%s,"mtpKind":"%s","engine":"%s","configured":%s,"network":%s,"omlxMTP":"%s","omlxTrusted":%s%s}\n' \
    "$encoded" "$format" "$bytes" "$mtp" "$kind" "$QWEN4_ENGINE" "$configured" "$network" "$QWEN4_OMLX_MTP" "$trusted" "$dflash"
}

qwen4i_probe() {
  local item
  qwen4_log() { :; }
  qwen4_load_config
  case "$1" in
    --check-model-json)
      [ "$#" = 2 ] && [ -n "$2" ] || return 64
      qwen4i_describe_model "$(qwen4i_abs "$2")" ;;
    --models-json)
      local selected="" rc=0
      if [ -n "$QWEN4_MODEL_PATH" ]; then
        selected="$(qwen4_validate_model "$QWEN4_MODEL_PATH" 2>/dev/null)" || selected=""
        [ -z "$selected" ] || qwen4i_describe_model "$selected" || :
      fi
      qwen4i_search_models >/dev/null || rc=$?
      for item in "${QWEN4I_FOUND[@]}"; do
        [ "$item" -ef "$selected" ] || qwen4i_describe_model "$item" || :
      done
      return "$rc" ;;
  esac
}
