#!/bin/bash
# Exercise installer and uninstall ownership using tiny model and projector fixtures.
set -euo pipefail
native="$PWD"
base="$(mktemp -d "$native/.build/auxiliary-test.XXXXXX")"
export LOCOPUS_LANGUAGE=en
export QWEN4_TEST_PATH="$1/stubs:/usr/bin:/bin:/usr/sbin:/sbin"
export QWEN4_TEST_SEARCH_ROOTS="$base/search"
mkdir -p "$QWEN4_TEST_SEARCH_ROOTS/Qwen4-35B-A3B" "$base/models"
name=mmproj-Qwen4-35B-A3B-F16.gguf
source="$QWEN4_TEST_SEARCH_ROOTS/Qwen4-35B-A3B/$name"
model="$base/models/model.gguf"
printf GGUF > "$model"
printf GGUF > "$source"
swiftc -D CLEANUP_TEST Tools/Cleanup.swift -o "$base/Cleanup"

install_fixture() {
    /bin/bash "$tools/lib/install.sh" --json --model "$model" --engine llama \
        --apps-dir "$HOME/Applications" > "$HOME/install.jsonl" 2> "$HOME/install.stderr"
}
purge_fixture() {
    /bin/bash "$tools/lib/remove-native.sh" --json --yes --purge > "$HOME/remove.jsonl"
    grep -q '"state":"finished"' "$HOME/remove.jsonl"
}

cat > "$base/fixture-build" <<'BUILDER'
#!/bin/bash
[ "$1" = --dest ] && [ "$2" = "$HOME/Applications" ] &&
    [ "$3" = --stage ] && [ "${4%/*}" = "$2" ] &&
    /usr/bin/ditto "$2/Locopus.app" "$4/Locopus.app"
BUILDER
chmod 700 "$base/fixture-build"

for scenario in same-size different-size same-bytes replaced legacy owned away; do
    export HOME="$base/$scenario" CFFIXED_USER_HOME="$base/$scenario"
    export QWEN4_STORE="$HOME/weights" QWEN4_BUILD_APPS="$base/fixture-build"
    unset QWEN4_HOME QWEN4_LOG_DIR
    app="$HOME/Applications/Locopus.app"
    tools="$app/Contents/Resources/Tools"
    dst="$QWEN4_STORE/$name"
    mkdir -p "$tools" "$app/Contents/MacOS" "$HOME/MockTrash" "$QWEN4_STORE"
    cp -R ../../bin ../../lib "$tools/"
    cp .build/Locopus.app/Contents/Info.plist "$app/Contents/"
    plutil -replace CFBundleIdentifier -string local.locopus.desktop "$app/Contents/Info.plist"
    cp "$base/Cleanup" "$app/Contents/MacOS/Cleanup"
    touch "$tools/.locopus-bundle"
    if [ "$scenario" = owned ]; then
        # Refusing a local cleanup target must happen before touching an external program.
        mkdir -p "$HOME/.local/bin" "$HOME/.local/share/claude/versions" "$HOME/Library/Preferences" "$HOME/stubs"
        printf '#!/bin/bash\nexit 0\n' > "$HOME/.local/share/claude/versions/1.2.3"
        chmod +x "$HOME/.local/share/claude/versions/1.2.3"
        ln -s "$HOME/.local/share/claude/versions/1.2.3" "$HOME/.local/bin/claude"
        printf '#!/bin/bash\nexit 1\n' > "$HOME/stubs/pgrep"
        printf '#!/bin/bash\ntouch "$HOME/trash-invoked"; mv "$1" "$HOME/mock-claude"\n' > "$HOME/stubs/trash"
        chmod +x "$HOME/stubs/"*
        touch "$HOME/unrelated"
        ln -s "$HOME/unrelated" "$HOME/Library/Preferences/local.locopus.desktop.plist"
        if QWEN4_TEST_PATH="$HOME/stubs:$QWEN4_TEST_PATH" /bin/bash "$tools/lib/remove-native.sh" \
            --json --yes --remove-claude > "$HOME/preflight.jsonl"; then exit 1; fi
        grep -q '"errorCode":"TRASH"' "$HOME/preflight.jsonl"
        if [ -e "$HOME/trash-invoked" ]; then echo 'FAIL: removed a program before cleanup validation' >&2; exit 1; fi
        test -x "$HOME/.local/bin/claude"
        unlink "$HOME/Library/Preferences/local.locopus.desktop.plist"
        echo 'OK: validates local cleanup targets before removing a shared program'
        # A running copy of the Claude Code that would be trashed stops removal before anything moves.
        claude="$HOME/.local/share/claude/versions/1.2.3"
        printf '#include <unistd.h>\nint main(void) { sleep(30); return 0; }\n' | TMPDIR="$base" cc -x c -o "$claude" -
        "$HOME/.local/bin/claude" & busy=$!
        for _ in 1 2 3 4 5 6 7 8 9 10; do [ -n "$(/usr/sbin/lsof -t -- "$claude")" ] && break; sleep 0.1; done
        if QWEN4_TEST_PATH="$HOME/stubs:$QWEN4_TEST_PATH" /bin/bash "$tools/lib/remove-native.sh" \
            --json --yes --remove-claude > "$HOME/busy.jsonl"; then kill "$busy"; exit 1; fi
        kill "$busy"; wait "$busy" 2>/dev/null || :
        grep -q '"errorCode":"PROGRAMS_CHECK"' "$HOME/busy.jsonl"
        grep -qF '"detail":"Claude Code is running. Quit it and retry."' "$HOME/busy.jsonl"
        if [ -e "$HOME/trash-invoked" ] || [ ! -d "$app" ]; then echo 'FAIL: moved files while Claude Code was running' >&2; exit 1; fi
        echo 'OK: a running Claude Code stops removal before anything moves'
    fi
    case "$scenario" in
        same-bytes) printf GGUF > "$dst" ;;
        same-size) printf HOME > "$dst" ;;
        different-size) printf PERSONAL > "$dst" ;;
    esac
    if [ "$scenario" = same-size ] || [ "$scenario" = different-size ]; then
        # Start with a completed installation so purge has a model after the failed retry.
        mv "$dst" "$HOME/original"
        mv "$source" "$HOME/search-paused"
        install_fixture
        mv "$HOME/search-paused" "$source"
        cp "$HOME/original" "$dst"
        if install_fixture; then
            echo "FAIL: installer accepted a projector conflict ($scenario)" >&2
            exit 1
        fi
        grep -q '"errorCode":"PROJECTOR_CONFLICT"' "$HOME/install.jsonl"
        grep -F "$name" "$HOME/install.stderr" | grep -qi 'already exists'
        cmp "$HOME/original" "$dst"
        purge_fixture
        cmp "$HOME/original" "$dst"
    else
        install_fixture
        grep -q '"state":"finished"' "$HOME/install.jsonl"
        cmp "$source" "$dst"
        case "$scenario" in
            replaced) printf SWAP > "$dst" ;;
            legacy)
                config="$HOME/Library/Application Support/Locopus/config.env"
                sed -i '' '/^QWEN4_FILE_RECORDS=/d' "$config"
                printf 'QWEN4_ADDED_FILES="%s"\n' "$dst" >> "$config"
                ;;
            away)
                # The model's drive is not connected: purge removes what it can reach and keeps going.
                config="$HOME/Library/Application Support/Locopus/config.env"
                missing="/Volumes/Locopus test drive $$"
                [ ! -e "$missing" ] || exit 1
                records="$(sed -n 's/^QWEN4_FILE_RECORDS="\(.*\)"$/\1/p' "$config")"
                sed -i '' -e '/^QWEN4_FILE_RECORDS=/d' -e '/^QWEN4_MODEL_PATH=/d' "$config"
                printf 'QWEN4_MODEL_PATH="%s/model.gguf"\n' "$missing" >> "$config"
                printf 'QWEN4_FILE_RECORDS="%s|4:%s %s/%s"\n' "$records" \
                    "$(printf GGUF | shasum -a 256 | cut -d' ' -f1)" "$missing" "$name" >> "$config"
                ;;
        esac
        if [ "$scenario" = owned ] || [ "$scenario" = away ]; then
            # Setup makes ~/Models for DFlash2: it goes with the draft unless it holds something else.
            config="$HOME/Library/Application Support/Locopus/config.env"
            mkdir -p "$HOME/Models/DFlash2"; cp "$source" "$HOME/Models/DFlash2/config.json"; cp "$source" "$HOME/Models/DFlash2/model.safetensors"
            [ "$scenario" = owned ] || touch "$HOME/Models/his-model.gguf"
            sum="4:$(printf GGUF | shasum -a 256 | cut -d' ' -f1)"
            sed -i '' "s#^QWEN4_FILE_RECORDS=\"\(.*\)\"\$#QWEN4_FILE_RECORDS=\"\1|$sum,$sum $HOME/Models/DFlash2\"#" "$config"
        fi
        purge_fixture
        [ ! -e "$HOME/Models/DFlash2" ]
        if [ "$scenario" = owned ]; then [ ! -e "$HOME/Models" ]
        elif [ "$scenario" = away ]; then [ "$(ls "$HOME/Models")" = his-model.gguf ]; fi
        case "$scenario" in
            replaced) grep -qx SWAP "$dst" ;;
            owned|away) [ ! -e "$dst" ] && cmp "$source" "$HOME/MockTrash/0" ;;
            *) cmp "$source" "$dst" ;;
        esac
    fi
    echo "OK: auxiliary file ownership ($scenario)"
done
