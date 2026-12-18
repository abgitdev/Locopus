# Locopus native targets

Run from the repository root on Apple Silicon with Swift and the macOS SDK.

- `app/native/build.sh` builds the installer at `app/native/Locopus.app`. Keep the installer inside the checkout. Confirming installation runs the actual installer.
- `app/build-apps.sh --dest "$PWD/app/native/Launcher"` builds a standalone launcher at `app/native/Launcher/Locopus.app`. Its scripts live in `Contents/Resources/Tools`, with no embedded checkout path. It still requires the selected model and external tools.

The launcher uses the packaged `locopus` CLI and its own data and logs. Run `bin/locopus --help` in the checkout to list commands. Commands run from the checkout use `runtime/` by default. See `lib/product.sh`. The desktop reads `status --json`. The installer supports `--check-mac-json`, `--models-json` and `--check-model-json PATH` for read-only queries. The internal installation command uses `--json` as its first argument and requires a model. Only a final success event plus a zero process exit counts as success.

Use the installed launcher's settings for removal. It requires stopped sessions and confirmation. Backup files contain selected preferences and recent paths only. Keep them private.

## Local release builds

The launcher target includes first-run setup. Outside the system or personal Applications folder it runs setup and copies the verified bundle. In Applications it opens the desktop once config.env and installation.complete exist. The source-only installer remains a separate development target.

For a DMG-only release, run `./Release/package.sh "$output"` from `app/native` with an absolute path to a new directory. Include the printed SHA-256 on the release page.

For signed automatic updates, use absolute paths for a new output directory and the local signing utility.

```sh
./Release/package.sh "$output" "$signer"
```

Set the release version, increasing build number and repository in lib/product.sh. The package script builds an ad hoc app, verifies the read-only DMG, derives the update ZIP from that image and signs the metadata and archive with the existing Ed25519 key. The two 64-byte signatures in update.sig cover the exact bytes of update.json and the ZIP, in that order. The tag format is vMAJOR.MINOR.PATCH. Only Resources/UpdateKey.pub belongs in the bundle. Keep the signing utility and Keychain entry private. Do not regenerate the key for a subsequent release.

## Interface languages

The SwiftUI installer and desktop use Russian and English string tables. The first screen and Settings sidebar let you override the system language. Terminal sessions opened by the app use that selection. For direct CLI use, set LOCOPUS_LANGUAGE to en or ru to override the shell locale. Engine and dependency output keeps its original language.
