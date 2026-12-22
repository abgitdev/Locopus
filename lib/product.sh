# Stable identity and writable paths for the installed application.
LOCOPUS_NAME=Locopus
LOCOPUS_ID=local.locopus.desktop
LOCOPUS_REPOSITORY=abgitdev/Locopus
LOCOPUS_VERSION=1.1.0
LOCOPUS_BUILD=23
LOCOPUS_DATA="$HOME/Library/Application Support/$LOCOPUS_NAME"
LOCOPUS_LOGS="$HOME/Library/Logs/$LOCOPUS_NAME"
if [ -f "$QWEN4_ROOT/.locopus-bundle" ] || [ "${LOCOPUS_INSTALL:-}" = 1 ]; then
  export QWEN4_HOME="${QWEN4_HOME:-$LOCOPUS_DATA}" QWEN4_LOG_DIR="${QWEN4_LOG_DIR:-$LOCOPUS_LOGS}"
fi
