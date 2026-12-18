# Source from bash 3.2+. No output in interactive mode.
_locopus_json_string() {
    local value="$1" LC_ALL=C
    value=${value//\\/\\\\}
    value=${value//\"/\\\"}
    value=${value//$'\n'/\\n}
    value=${value//$'\r'/\\r}
    value=${value//$'\t'/\\t}
    [[ "$value" != *[[:cntrl:]]* ]] || return 64
    printf '"%s"' "$value"
}

# operation step total phase state key error_code_or_empty [name value]...
locopus_event() {
    [[ ${LOCOPUS_EVENTS:-} == jsonl ]] || return 0
    (( $# >= 7 && ($# - 7) % 2 == 0 )) || return 64
    local op="$1" step="$2" total="$3" phase="$4" state="$5" key="$6" err="$7"
    local field encoded params='' code=null
    shift 7
    [[ $op == install || $op == uninstall ]] || return 64
    [[ $step =~ ^[1-9][0-9]{0,5}$ && $total =~ ^[1-9][0-9]{0,5}$ ]] || return 64
    (( step <= total )) || return 64
    for field in "$phase" "$key"; do
        [[ $field =~ ^[a-zA-Z0-9_.-]+$ ]] || return 64
    done
    case "$state" in
        failed) [[ $err =~ ^[A-Z0-9_]+$ ]] || return 64; code="\"$err\"" ;;
        started|completed|skipped|finished) [[ -z $err ]] || return 64 ;;
        *) return 64 ;;
    esac
    [[ $state != finished || $step == "$total" ]] || return 64
    while (( $# )); do
        [[ $1 =~ ^[a-zA-Z][a-zA-Z0-9_]*$ ]] || return 64
        encoded=$(_locopus_json_string "$2") || return 64
        params="${params}${params:+,}\"$1\":$encoded"
        shift 2
    done
    printf '{"version":1,"operation":"%s","step":%s,"total":%s,"phase":"%s","state":"%s","key":"%s","params":{%s},"errorCode":%s}\n' \
        "$op" "$step" "$total" "$phase" "$state" "$key" "$params" "$code"
}
