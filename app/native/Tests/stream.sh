#!/bin/bash
set -euo pipefail
source ../../lib/events.sh
unset LOCOPUS_EVENTS
[[ -z "$(locopus_event install 1 12 brew started brew.start '')" ]]
export LOCOPUS_EVENTS=jsonl
if locopus_event install 13 12 brew started brew.start ''; then exit 1; fi
if locopus_event install 1 12 brew failed brew.error ''; then exit 1; fi
if locopus_event install 1 12 brew started brew.start '' value $'\001'; then exit 1; fi
locopus_event install 1 12 brew started brew.start '' path $'Путь "Q"\\test\n\tстрока'
locopus_event install 1 12 brew skipped brew.present '' version '1.2'
locopus_event install 12 12 icons completed icons.ready ''
locopus_event install 12 12 setup finished install.done ''
locopus_event uninstall 1 3 backup failed backup.write BACKUP_WRITE
