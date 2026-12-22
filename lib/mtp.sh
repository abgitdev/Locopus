# The status panel polls repeatedly. Reuse the probe while all model files are unchanged.
qwen4_has_embedded_mtp() {
  local model="$1" stamp="" cached result=1 tmp part file="${QWEN4_HOME:-}/mtp-gguf-v3.cache"
  [ -r "$model" ] || return 2
  local parts=("$model")
  if [ -d "$model" ]; then
    for part in "$model/model.safetensors.index.json" "$model"/*.safetensors; do
      [ -f "$part" ] && parts+=("$part")
    done
  fi
  case "$model" in
    *-00001-of-[0-9][0-9][0-9][0-9][0-9].gguf)
      for part in "${model%-00001-of-*}"-?????-of-"${model##*-of-}"; do
        [ "$part" != "$model" ] && [ -f "$part" ] && parts+=("$part")
      done ;;
  esac
  if [ -n "${QWEN4_HOME:-}" ] && [ -d "$QWEN4_HOME" ]; then
    stamp="$(stat -Lf '%d:%i:%z:%.9Fm:%.9Fc' "${parts[@]}" 2>/dev/null)" || stamp=""
    if [ -n "$stamp" ] && [ -f "$file" ] && IFS='|' read -r cached result < "$file" &&
       [ "$cached" = "${stamp//$'\n'/,}" ]; then
      case "$result" in 0|1|2) return "$result" ;; esac
    fi
    result=1
  fi
  if [ -d "$model" ]; then qwen4_probe_mlx_mtp "$model"; result=$?
  else
    for part in "${parts[@]}"; do
      if qwen4_probe_embedded_mtp "$part"; then result=0; break
      elif [ "$?" = 2 ]; then result=2; fi
    done
  fi
  if [ -n "$stamp" ] && [ "$stamp" = "$(stat -Lf '%d:%i:%z:%.9Fm:%.9Fc' "${parts[@]}" 2>/dev/null)" ] &&
     tmp="$(mktemp "$file.XXXXXX" 2>/dev/null)"; then
    if ! { printf '%s|%s\n' "${stamp//$'\n'/,}" "$result" > "$tmp" && mv -f "$tmp" "$file"; }; then
      rm -f "$tmp"
    fi
  fi
  return "$result"
}

# Read GGUF tensor names without mapping weights. A NextN metadata flag alone can survive an export.
qwen4_probe_embedded_mtp() {
  /usr/bin/perl -e '
    use strict;
    open my $fh, "<:raw", $ARGV[0] or exit 2;
    my $end = -s $fh;
    my $offset = 0;
    sub take {
      my ($n) = @_;
      exit 2 if $n > $end - $offset;
      $offset += $n;
      read($fh, my $b, $n) == $n or exit 2;
      return $b;
    }
    sub skip {
      my ($n) = @_;
      if ($n <= 4096) { take($n); return }
      exit 2 if $n > $end - $offset;
      $offset += $n;
      seek($fh, $offset, 0) or exit 2;
    }
    sub u32 { unpack "V", take(4) }
    sub u64 { unpack "Q<", take(8) }
    take(4) eq "GGUF" or exit 2;
    my $version = u32();
    exit 2 unless $version == 2 || $version == 3;
    my $tensors = u64();
    my $count = u64();
    my @sizes = (1,1,2,2,4,4,4,1,0,0,8,8,8);
    while ($count-- > 0) {
      my $length = u64();
      exit 2 if $length == 0 || $length > 65535;
      skip($length);
      my $type = u32();
      if ($type == 8) { skip(u64()); next }
      my $items = 1;
      if ($type == 9) {
        $type = u32(); $items = u64();
        if ($type == 8) {
          exit 2 if $items > int(($end - $offset) / 8);
          while ($items-- > 0) { skip(u64()) }
          next;
        }
      }
      exit 2 unless $sizes[$type] && $items <= int(($end - $offset) / $sizes[$type]);
      skip($sizes[$type] * $items);
    }
    while ($tensors-- > 0) {
      my $length = u64();
      exit 2 if $length == 0 || $length > 65535;
      my $name = take($length);
      my $dimensions = u32();
      exit 2 if $dimensions > 4;
      skip(8 * $dimensions + 12);   # dimensions, ggml type, data offset
      exit 0 if $name =~ /(?:^|\.)(?:nextn|mtp)\./;
    }
    exit 1;
  ' "$1" 2>/dev/null
}

# Only weight names count. An architecture or a model name cannot prove its export kept MTP.
qwen4_probe_mlx_mtp() {
  /usr/bin/perl -MJSON::PP -e '
    use strict;
    my ($dir) = @ARGV;
    sub mtp_name { $_[0] =~ /(?:^|\.)(?:mtp|nextn)\./ }
    my $index = "$dir/model.safetensors.index.json";
    if (-f $index) {
      open my $fh, "<:raw", $index or exit 2;
      exit 2 if -s $fh > 16 * 1024 * 1024;
      local $/;
      my $map = eval { decode_json(scalar <$fh>)->{weight_map} };
      exit 2 unless ref($map) eq "HASH";
      my @names = grep { mtp_name($_) } keys %$map;
      for my $name (@names) {
        my $file = $map->{$name};
        exit 2 unless defined($file) && $file =~ /\A[^\/]+\.safetensors\z/ &&
          -r "$dir/$file" && -s "$dir/$file";
      }
      exit(@names ? 0 : 1);
    }
    my ($seen, $invalid);
    opendir my $directory, $dir or exit 2;
    for (grep { /\.safetensors\z/ } readdir $directory) {
      $seen = 1;
      open my $fh, "<:raw", "$dir/$_" or do { $invalid = 1; next };
      my ($size, $header);
      if (read($fh, $size, 8) != 8) { $invalid = 1; next }
      my $length = unpack "Q<", $size;
      if ($length > 16 * 1024 * 1024 || read($fh, $header, $length) != $length) {
        $invalid = 1; next;
      } else {
        my $tensors = eval { decode_json($header) };
        if (ref($tensors) ne "HASH") { $invalid = 1; next }
        exit 0 if grep { mtp_name($_) } keys %$tensors;
      }
    }
    exit($seen && !$invalid ? 1 : 2);
  ' "$1" 2>/dev/null
}

qwen4_mtp_kind() {
  local result
  if [ -d "$QWEN4_MODEL_PATH" ]; then
    if qwen4_has_embedded_mtp "$QWEN4_MODEL_PATH"; then printf 'mlx'
    elif [ "$?" = 1 ]; then printf 'none'
    else printf 'unknown'; fi
  elif [ -f "$QWEN4_MODEL_PATH" ]; then
    if qwen4_has_embedded_mtp "$QWEN4_MODEL_PATH"; then printf 'embedded'; return; else result=$?; fi
    if [ -n "$(qwen4_mtp_path)" ]; then printf 'external'
    elif [ "$result" = 1 ]; then printf 'none'
    else printf 'unknown'; fi
  else printf 'unknown'; fi
}

qwen4_can_mtp() {
  case "$(qwen4_mtp_kind)" in embedded|external) return 0 ;; *) return 1 ;; esac
}
