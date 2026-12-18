# Locopus architecture

Locopus prepares the local model and passes Claude Code the endpoint, the running server's
context limit and the session options chosen by the user. Claude Code manages its tools,
compaction and other session settings. The Locopus profile is separate from the standard
Claude Code profile.

## Setup and local state

The disk image contains one SwiftUI app. Its setup wizard checks the Mac, discovers models,
installs missing dependencies and copies the verified app to Applications. A Bash helper sends
JSON Lines events over a dedicated descriptor. Setup succeeds only when the helper emits a
final event and exits with status 0.

The installed app stores data in `~/Library/Application Support/Locopus` and logs in
`~/Library/Logs/Locopus`. Commands run from a checkout use `runtime/`. The installed app loads
its tools from `Contents/Resources/Tools`.

## Models and sessions

- oMLX runs MLX models with optional Lightning MTP in a separate local profile.
- Splash runs MLX and GGUF models with DFlash2. llama.cpp runs GGUF models and can use an
  embedded or separate MTP head. Changing to a compatible model preserves the engine selection.
- A split GGUF model uses its first shard and the neighboring files in the same set. Locopus
  reads tensor names from each shard's header to detect embedded MTP.
- Locopus opens Terminal when the user confirms a session. Claude Code connects to the
  loopback server at `127.0.0.1` using a local key and receives the running server's context limit.
- Context applies to the server. Changing the model, engine or context requires a restart.
  Permissions apply to the selected Terminal window.
- The server stays running until the idle timer expires. The timer starts after all client
  windows have closed and outstanding requests have finished.

## Updates and removal

For DMG-only releases, Locopus opens the release page for manual installation.
For automatic updates, Locopus checks the update metadata, size, SHA-256 checksum and Ed25519 signature. The previous
app stays on the same volume until the new version confirms startup.

Removal starts in the sidebar and offers a preferences backup. Confirmed app files move to
Trash. Installed engines and Claude Code can be selected separately. The main model weights
and project folders remain in place.
