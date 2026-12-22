# Locopus

Locopus helps you set up a local model, choose an engine, and open a session. It passes the model address and available context to Claude Code. Configure tools, auto-compaction, and other session preferences in Claude Code. Permissions selected in Locopus apply to the new session.

Drag Locopus into Applications and open it. You need a Mac with Apple silicon, at least 32 GB of unified memory, and macOS 26.4 or later. On M1 and M2, use oMLX for MLX folders and llama.cpp for GGUF: select a folder with one model or any GGUF part. On M3 and later, Splash is also available for both. Setup and updates require internet access.

If you launched the installer from the disk image, it will copy the app to Applications. Choose Open Locopus when finished and eject the disk image.

Choose a project folder, context and permissions. Confirm to open Terminal and start the model. Context is shared by the server. Permissions apply to this session. Closing the last session stops the idle server. Review the permission mode before working on important files.

Settings → Updates and logs has separate controls for Locopus and Claude Code. End sessions and stop the model before updating. Engine Updates installs a missing engine and handles one Homebrew formula and its dependencies at a time. You can revert in Locopus while Homebrew retains the previous version.

For MTP, select llama.cpp + MTP under Model and engine, then choose a GGUF folder. Splash uses DFlash2 with MLX. Locopus stores DFlash2 in `~/Models/DFlash2/` by default and reuses it when you switch models.

For MLX, you can also use oMLX: select it under Model and engine. If it is missing, Locopus downloads the official release, checks its signature and puts it in Applications. To update it later, open Engine Updates under Updates and logs. Locopus uses a separate oMLX profile. Muse Glimmer has no built-in MTP, so in oMLX it runs with DFlash2. If the model needs custom Python code, allow it only for a source you trust.

### Choosing Lightning MTP depth

MTP can speed up generation. The built-in MTP head drafts a continuation and the model verifies several tokens together. Depth controls how many tokens are proposed in each step. It does not change the context size or reasoning effort.

- **Auto** adjusts depth during generation. Start here.
- **1–8** fix the depth. For example, depth 4 drafts four tokens per step. If the model rejects many suggestions, the extra work can slow generation.
- **Off** disables MTP so you can measure baseline generation speed.

Restart the server after changing depth. Compare identical prompts with the same context length. Start with Auto and compare depths 1 and 2. Auto can switch to standard generation and test MTP again. After a response the count shows accepted tokens out of those checked in the last MTP segment.

### oMLX speed and memory

Choose simultaneous requests under Context and memory. With a limit of 1, chat and background requests queue. At 2 or above they can compete for resources. Restart the server after a change.

Status lists the most recent completion first, including background requests. Average speed includes the wait for the first token. Claude Code may send extensive instructions on the first turn. Later turns may reuse cached input.

If the full model exceeds available memory, oMLX can keep the N-gram table on SSD to save memory at a potential cost to speed. Model load size, the Metal limit and process RSS measure different things. Do not add them together.

### Qwen4 reasoning effort

When Qwen4 runs through Splash, a `medium` request from Claude Code uses `high`, and `max` uses `xhigh`. Each pair gives the model template the same effort. The effort setting is passed to the template and carries no fixed token budget. [Splash documentation](https://github.com/incoai/splash/blob/main/docs/server.md#default-reasoning-effort)

### Uninstall and preferences

End sessions and choose Uninstall Locopus in the sidebar. Select only shared programs you want to remove for other projects as well. Backups are optional. Backups contain preferences and recent project paths. Conversations, credentials, project contents and models are excluded.

### Reading oMLX speeds

Status lists one row per server request, most recent completion first. Claude Code can send multiple requests per turn, including background requests. Terminal times the entire turn.

**Total** is the elapsed time on the server. **Decode** is the generation rate after the first token. **Average** includes time to first token. For example, 200 output tokens in 10 seconds average 20 tokens/s. Output can include reasoning tokens. The oMLX completion log does not give exact time to first token, input or cache counts per request.
