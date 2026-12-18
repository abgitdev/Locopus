<p align="center"><img src="docs/images/hero.png" width="100%" alt="Locopus: Claude Code with a local Qwen4 model on your Mac"></p>

<p align="center">
  <a href="https://github.com/abgitdev/Locopus/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/abgitdev/Locopus?label=release&labelColor=1b1b1f&color=7c5cff"></a>
  <a href="https://github.com/abgitdev/Locopus/releases"><img alt="Downloads" src="https://img.shields.io/github/downloads/abgitdev/Locopus/total?label=downloads&labelColor=1b1b1f&color=7c5cff"></a>
  <a href="https://github.com/abgitdev/Locopus/actions/workflows/build.yml"><img alt="Build status" src="https://img.shields.io/github/actions/workflow/status/abgitdev/Locopus/build.yml?branch=main&label=build&labelColor=1b1b1f"></a>
  <a href="https://github.com/abgitdev/Locopus/actions/workflows/ci.yml"><img alt="CI status" src="https://img.shields.io/github/actions/workflow/status/abgitdev/Locopus/ci.yml?branch=main&label=CI&labelColor=1b1b1f"></a>
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-2ea44f?labelColor=1b1b1f"></a>
  <img alt="Free, no subscriptions" src="https://img.shields.io/badge/price-free%2C%20no%20subscriptions-2ea44f?labelColor=1b1b1f">
  <img alt="The model runs locally" src="https://img.shields.io/badge/privacy-model%20runs%20locally-2ea44f?labelColor=1b1b1f">
</p>

<p align="center">
  <img alt="macOS 26.4 or later" src="https://img.shields.io/badge/macOS-26.4%2B-d1d1d6?labelColor=1b1b1f">
  <img alt="Apple Silicon" src="https://img.shields.io/badge/Apple%20Silicon-arm64-d1d1d6?labelColor=1b1b1f">
  <img alt="Tested on Mac mini M4 with 32 GB" src="https://img.shields.io/badge/tested-Mac%20mini%20M4%20%C2%B7%2032%20GB-6e7681?labelColor=1b1b1f">
  <img alt="Languages: English and Russian" src="https://img.shields.io/badge/languages-English%20%C2%B7%20Russian-8957e5?labelColor=1b1b1f">
</p>

<p align="center">
  <a href="#tested-models"><img alt="9 tested models" src="https://img.shields.io/badge/tested%20models-9-7c5cff?labelColor=1b1b1f"></a>
  <img alt="Formats: MLX and GGUF" src="https://img.shields.io/badge/formats-MLX%20%7C%20GGUF-7c5cff?labelColor=1b1b1f">
  <img alt="Engines: Splash, oMLX, llama.cpp" src="https://img.shields.io/badge/engines-Splash%20%7C%20oMLX%20%7C%20llama.cpp-6e7681?labelColor=1b1b1f">
  <img alt="DFlash2 acceleration" src="https://img.shields.io/badge/DFlash2-acceleration-6e7681?labelColor=1b1b1f">
  <img alt="Lightning MTP: Auto or depth 1 to 8" src="https://img.shields.io/badge/Lightning%20MTP-Auto%20%C2%B7%201%E2%80%938-6e7681?labelColor=1b1b1f">
  <img alt="Native SwiftUI app" src="https://img.shields.io/badge/app-native%20SwiftUI-6e7681?labelColor=1b1b1f">
  <a href="https://www.virustotal.com/gui/file/26487f79057c913deb7b57fa3ad2eb8c2070c0fd7b301ba8b6cb735f5a815bb8"><img alt="VirusTotal: Locopus 1.0.0 DMG is clean" src="https://img.shields.io/badge/VirusTotal-clean-2ea44f?labelColor=1b1b1f"></a>
</p>

<h3 align="center">Run Claude Code on your Mac with a local Qwen4 model.<br>One app sets up the engine, loads the model and opens your project in Terminal.</h3>

<p align="center">
  <a href="https://github.com/abgitdev/Locopus/releases/latest"><b>Download the DMG</b></a> ·
  <a href="#install">Install</a> ·
  <a href="#what-you-can-do">What you can do</a> ·
  <a href="#tested-models">Tested models</a> ·
  <a href="#build-from-source">Build from source</a>
</p>

<p align="center"><img src="docs/images/tour.gif" width="100%" alt="A tour of Locopus Settings: status, permissions, context and memory, updates and logs"></p>

## What Locopus is

Locopus is a free macOS app that connects [Claude Code](https://github.com/anthropics/claude-code) to a Qwen4-35B-A3B model running on your own Mac. Pick a project folder, choose the context size and permissions, and Locopus starts the local server and opens Claude Code in Terminal, already pointed at it.

- **Generation runs on your Mac.** Claude Code talks to a server at `127.0.0.1`. Your prompts and code are processed by the local model. Claude Code features, integrations and commands you run in a project can still use the internet.
- **Four engines in one place.** Splash with DFlash2, oMLX with Lightning MTP, llama.cpp, and llama.cpp with MTP. Switch between them in Settings.
- **MLX and GGUF.** Use an MLX folder or a GGUF file, including split GGUF sets.
- **Live status.** Server state, the last requests with their speed, acceleration counters, and Mac telemetry: CPU, RAM, model drive, temperatures and power.
- **English and Russian.** The whole interface and the Terminal messages Locopus prints are available in both languages. Choose on the first screen or at the bottom of the Settings sidebar.

## Install

<p align="center"><img src="docs/images/install.gif" width="100%" alt="The setup wizard: Mac check, model choice, engine choice and installation"></p>

1. Download `Locopus-1.0.0.dmg` from the [latest release](https://github.com/abgitdev/Locopus/releases/latest).
2. Optional: in Terminal, type `shasum -a 256 `, drag in the DMG and press Return. Compare the result with the SHA-256 on the release page.
3. Open the disk image and drag Locopus to Applications.
4. Open Locopus. The setup wizard checks your Mac, finds models on your drives and suggests an engine.
5. Confirm setup. Locopus installs the selected engine and Claude Code if they are missing. For Splash it downloads, if needed, DFlash2 (about 790 MB) to `~/Models/DFlash2/` and a Qwen4 tokenizer (24 MB) to its cache, and reuses them across models.
6. Select **Open Locopus** and eject the disk image.

If setup stops partway through, select Retry. Components that are already installed stay in place. Locopus never asks for your Mac password. If Homebrew is missing, follow the [Homebrew instructions](https://brew.sh/) and select Retry.

<p align="center"><img src="docs/images/install-drag.gif" width="70%" alt="Dragging Locopus to Applications"></p>

<details>
<summary><b>Setup screens</b></summary>
<br>
<table>
  <tr>
    <td><img src="docs/images/install-1-dmg.png" alt="The Locopus disk image"></td>
    <td><img src="docs/images/install-2-check.png" alt="Check your Mac: chip, macOS version and memory"></td>
  </tr>
  <tr>
    <td><img src="docs/images/install-3-model-search.png" alt="Searching drives for models"></td>
    <td><img src="docs/images/install-4-downloads-access.png" alt="macOS asks for access to the Downloads folder during the model search"></td>
  </tr>
  <tr>
    <td><img src="docs/images/install-5-confirm.png" alt="Start installation: what setup will install and download"></td>
    <td><img src="docs/images/install-6-progress.png" alt="Installation progress, step 8 of 12"></td>
  </tr>
  <tr>
    <td colspan="2" align="center"><img src="docs/images/install-7-complete.png" width="50%" alt="Installation complete"></td>
  </tr>
</table>
</details>

### First launch

Locopus is free and ad hoc signed. It has no Apple Developer ID and is not notarized, so macOS asks once before the first launch:

1. Open Locopus from Applications. macOS shows a warning. Close it.
2. Open **System Settings → Privacy & Security**, scroll down and select **Open Anyway** next to Locopus.
3. Confirm. Later launches open normally.

See [Apple's instructions](https://support.apple.com/en-us/102445). If macOS reports damage or malware, stop and check where the file came from.

## What you can do

### Start a session in your project

<p align="center"><img src="docs/images/new-session.gif" width="100%" alt="Choosing a project folder, context size and permissions for a new session"></p>

Choose a project folder, then set the context size for the server and the permissions for the new window. Locopus loads the model and opens Claude Code in Terminal. Recent folders appear on the start screen next time.

<table>
  <tr>
    <td><img src="docs/images/session-1-choose-folder.png" alt="Where should Claude Code open"></td>
    <td><img src="docs/images/session-2-project.png" alt="A recent project folder"></td>
  </tr>
  <tr>
    <td><img src="docs/images/session-3-context.png" alt="Session context from 8K to 1M tokens"></td>
    <td><img src="docs/images/session-4-permissions.png" alt="Permissions for this session"></td>
  </tr>
</table>

Context goes up to 1M tokens (1,048,576), the native window of Qwen4-35B-A3B. Permissions follow Claude Code's modes: your Claude Code settings, Ask first, Plan (read only), Accept edits, Auto, or Full access. Full access asks for confirmation first.

<p align="center"><img src="docs/images/session-5-full-access.png" width="60%" alt="Confirmation before Full access"></p>

### Work in Claude Code with a local model

<p align="center"><img src="docs/images/claude-code-session.gif" width="100%" alt="Claude Code answering in Terminal while Qwen4 runs locally"></p>

Claude Code runs as usual, with `local/qwen4` as its model and the local server as its endpoint. Locopus keeps a separate Claude Code profile, so your regular profile and chats stay untouched.

<table>
  <tr>
    <td><img src="docs/images/claude-code-1-chat.png" alt="Claude Code with local/qwen4"></td>
    <td><img src="docs/images/claude-code-3-status.png" alt="Claude Code status: local base URL and model"></td>
  </tr>
  <tr>
    <td colspan="2" align="center"><img src="docs/images/claude-code-2-effort.png" width="50%" alt="Claude Code effort settings in a Locopus session"></td>
  </tr>
</table>

### Splash + DFlash2 at work

<p align="center"><img src="docs/images/status-splash-dflash2.png" width="100%" alt="Status during a Claude Code session: Splash with DFlash2 active, recent requests and Mac telemetry"></p>

Status shows what the engine is doing right now. During a real Claude Code session with a GGUF model, Splash reports DFlash2 as active with its accepted draft tokens, and each of the last requests shows input and cached tokens, output, input and reply speed, and time to first token. Choose how many of the last five requests to show and copy them in one click.

### Choose the engine and acceleration

<table>
  <tr>
    <td><img src="docs/images/settings-2-engine-splash.png" alt="Model and engine with Splash and DFlash2"></td>
    <td><img src="docs/images/settings-3-engine-omlx.png" alt="Model and engine with oMLX and Lightning MTP depth"></td>
  </tr>
</table>

| Engine | Formats | Acceleration |
|---|---|---|
| **Splash** | MLX, GGUF | DFlash2, a small draft model that speeds up replies |
| **oMLX** | MLX | Lightning MTP with the model's built-in head: Auto, a fixed depth from 1 to 8, or Off |
| **llama.cpp** | GGUF | None |
| **llama.cpp + MTP** | GGUF | An embedded or separate MTP head |

Depth is the number of tokens drafted per step. A higher depth can slow replies when the model rejects many of them, so start with Auto and compare. Splash requires an M3 or later chip. On M1 and M2, use GGUF with llama.cpp. oMLX is installed separately from its [releases page](https://github.com/jundot/omlx/releases). Locopus runs it with its own profile and port.

### Keep an eye on the server and your Mac

<table>
  <tr>
    <td><img src="docs/images/settings-1-status.png" alt="Status: server, model, engine, recent requests and Mac telemetry"></td>
    <td><img src="docs/images/settings-4-permissions.png" alt="Permissions for new sessions"></td>
  </tr>
  <tr>
    <td><img src="docs/images/settings-5-context-memory.png" alt="Context and memory"></td>
    <td><img src="docs/images/settings-6-updates-logs.png" alt="Updates and logs"></td>
  </tr>
</table>

| Settings | What it does |
|---|---|
| **Status** | Server state, open Claude Code windows, recent requests and Mac telemetry. Stop or restart the server. |
| **Model and engine** | Change the model, the engine and its acceleration, and see whether the engine accepts images. |
| **Permissions** | The default permission mode for new sessions, and macOS folder access. |
| **Context and memory** | Context limit, compact or clear a session, model memory limit and concurrent requests for oMLX. |
| **Updates and logs** | Versions, port, activity log, engine updates and restore from backup. |

The server stops by itself shortly after the last Claude Code window closes and its requests finish.

### Uninstall cleanly

<p align="center"><img src="docs/images/uninstall.gif" width="100%" alt="Uninstalling Locopus from Settings"></p>

Choose **Uninstall Locopus** in Settings. The app, its settings, caches, logs and its own Claude Code profile move to Trash. Your models and project folders stay in place. You choose whether to also remove DFlash2, Splash, llama.cpp and the Claude Code command-line tool, and whether to back up settings and recent projects first.

<details>
<summary><b>Uninstall screens</b></summary>
<br>
<table>
  <tr>
    <td><img src="docs/images/uninstall-1-options.png" alt="What moves to Trash and what stays"></td>
    <td><img src="docs/images/uninstall-2-confirm.png" alt="Confirmation before removing shared programs"></td>
  </tr>
  <tr>
    <td colspan="2" align="center"><img src="docs/images/uninstall-3-done.png" width="50%" alt="Locopus moved to Trash"></td>
  </tr>
</table>
</details>

## Tested models

All nine Qwen4-35B-A3B packages below were tested with Locopus 1.0.0 on a Mac mini M4 with 32 GB and work in Claude Code sessions.

| # | Package | Format | Source |
|---:|---|---|---|
| 1 | Qwen4-35B-A3B-oQ4e-mtp | MLX | [mlx-community](https://huggingface.co/mlx-community/Qwen4-35B-A3B-oQ4e-mtp) |
| 2 | Qwen4-35B-A3B-oQ3h-mtp | MLX | [Jundot](https://huggingface.co/Jundot/Qwen4-35B-A3B-oQ3h-mtp) |
| 3 | Qwen4-35B-A3B-MLX-4bit | MLX | [unsloth](https://huggingface.co/unsloth/Qwen4-35B-A3B-MLX-4bit) |
| 4 | Qwen4-35B-A3B-UD-Q4_K_M | GGUF | [unsloth](https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF) |
| 5 | Qwen4-35B-A3B-GSQ-RCO-IQ2_S | GGUF | [ISTA-DASLab](https://huggingface.co/ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF) |
| 6 | Qwen4-35B-A3B-GSQ-RCO-IQ3_S | GGUF | [ISTA-DASLab](https://huggingface.co/ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF) |
| 7 | Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS | GGUF | [ISTA-DASLab](https://huggingface.co/ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF) |
| 8 | Qwen4-35B-A3B-GSQ-RCO-Q2_K_XL | GGUF | [ISTA-DASLab](https://huggingface.co/ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF) |
| 9 | Qwen4-35B-A3B-Uncensored-AD-Q4_K_M | GGUF | [AtomicChat](https://huggingface.co/AtomicChat/Qwen4-35B-A3B-Uncensored-GGUF) |

**Not tested:** other Macs, including M1, M2 and M3 chips and Macs with more than 32 GB of memory, and other Qwen4 packages. Download the model yourself and check its model card for terms. Keep all parts of a split GGUF in one folder.

## Requirements

- A Mac with Apple silicon and at least 32 GB of unified memory.
- macOS 26.4 or later.
- A local Qwen4-35B-A3B model: an MLX folder with `config.json` and `.safetensors` weights, or a GGUF file.
- Internet access for setup, auxiliary files and updates. The model itself runs offline.

## Known limits

- Locopus is not notarized by Apple. macOS asks once on the first launch, as described above.
- To update Locopus 1.0.0, download the new DMG from the releases page and replace the app in Applications. **Update Locopus** in Settings opens that page.
- Splash requires an M3 or later chip.
- Locopus does not download the main model. Choose one from the table above or use your own Qwen4-35B-A3B package.
- Update Claude Code and the removal of shared programs affect every project that uses them.

## Build from source

Locopus is a native SwiftUI app with Bash tools. Building needs Apple silicon and Xcode 27 or its command-line tools. There are no other dependencies.

```bash
git clone https://github.com/abgitdev/Locopus.git
cd Locopus
app/build-apps.sh --dest "$PWD/app/native/Launcher"
```

The app appears in `app/native/Launcher/Locopus.app`. See the [build guide](app/native/README.md) for the installer target and DMG packaging.

## Documentation

- [Build guide](app/native/README.md)
- [Architecture](docs/DECISIONS.md)
- [Changelog](CHANGELOG.md)
- [Third-party notices](THIRD_PARTY_NOTICES.md)
- [Security policy](SECURITY.md)

Locopus is an independent project and is not affiliated with Anthropic, Alibaba Cloud or the authors of the engines and models it works with.

<p align="center">Released under the <a href="LICENSE">MIT License</a>.</p>

<p align="center">
  <a href="https://ko-fi.com/abgitdev"><img alt="Ko-fi" src="https://img.shields.io/badge/Ko--fi-abgitdev-ff5e5b?logo=ko-fi&logoColor=white&labelColor=1b1b1f"></a>
</p>
