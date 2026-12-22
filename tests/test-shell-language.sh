#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
ru="$(LOCOPUS_LANGUAGE=ru LANG=en_US.UTF-8 bin/locopus --help)"
en="$(LOCOPUS_LANGUAGE=en LANG=ru_RU.UTF-8 bin/locopus --help)"
system="$(env -u LOCOPUS_LANGUAGE -u LC_ALL -u LC_MESSAGES LANG=ru_RU.UTF-8 bin/locopus --help)"
printf '%s\n' "$ru" | grep -F 'на локальной модели' >/dev/null
printf '%s\n' "$en" | grep -F 'with a local model on this Mac' >/dev/null
[ "$system" = "$ru" ]
LOCOPUS_LANGUAGE=ru /bin/bash lib/install.sh --help | grep -F 'Установщик Locopus' >/dev/null
LOCOPUS_LANGUAGE=en /bin/bash lib/install.sh --help | grep -F 'Locopus setup' >/dev/null
echo 'OK: CLI and setup follow the selected language or shell locale'
