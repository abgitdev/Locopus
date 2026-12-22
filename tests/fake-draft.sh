# shellcheck shell=bash
# Sparse dummy weights exercise size checks without downloading a model.
make_fake_draft() {
  mkdir -p "$1"
  printf '{"architectures":["DFlash2"],"fake":true}\n' > "$1/config.json"
  [ -f "$1/model.safetensors" ] || mkfile -n 790326352 "$1/model.safetensors"
}
