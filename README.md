<p align="center"><img src="docs/images/hero.png" width="100%" alt="Locopus: Claude Code with a local model on your Mac"></p>

<p align="center">
  <a href="https://github.com/abgitdev/Locopus/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/abgitdev/Locopus?label=release&labelColor=1b1b1f&color=7c5cff"></a>
  <a href="https://github.com/abgitdev/Locopus/releases"><img alt="Downloads" src="https://img.shields.io/github/downloads/abgitdev/Locopus/total?label=downloads&labelColor=1b1b1f&color=7c5cff"></a>
  <a href="https://github.com/abgitdev/Locopus/actions/workflows/build.yml"><img alt="Build status" src="https://img.shields.io/github/actions/workflow/status/abgitdev/Locopus/build.yml?branch=main&label=build&labelColor=1b1b1f"></a>
  <a href="https://github.com/abgitdev/Locopus/actions/workflows/ci.yml"><img alt="CI status" src="https://img.shields.io/github/actions/workflow/status/abgitdev/Locopus/ci.yml?branch=main&label=CI&labelColor=1b1b1f"></a>
  <a href="https://github.com/abgitdev/Locopus/actions/workflows/tests.yml"><img alt="Tests status" src="https://img.shields.io/github/actions/workflow/status/abgitdev/Locopus/tests.yml?branch=main&label=tests&labelColor=1b1b1f"></a>
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-2ea44f?labelColor=1b1b1f"></a>
  <img alt="Free, no subscriptions" src="https://img.shields.io/badge/price-free%2C%20no%20subscriptions-2ea44f?labelColor=1b1b1f">
  <img alt="The model runs locally" src="https://img.shields.io/badge/privacy-model%20runs%20locally-2ea44f?labelColor=1b1b1f">
</p>

<p align="center">
  <img alt="macOS 27 or later" src="https://img.shields.io/badge/macOS-27%2B-d1d1d6?labelColor=1b1b1f">
  <img alt="Apple Silicon" src="https://img.shields.io/badge/Apple%20Silicon-arm64-d1d1d6?labelColor=1b1b1f">
  <img alt="Tested on Mac mini M4 with 32 GB" src="https://img.shields.io/badge/tested-Mac%20mini%20M4%20%C2%B7%2032%20GB-6e7681?labelColor=1b1b1f">
  <img alt="Languages: English and Russian" src="https://img.shields.io/badge/languages-English%20%C2%B7%20Russian-8957e5?labelColor=1b1b1f">
</p>

<p align="center">
  <a href="#tested-models"><img alt="14 tested model packages" src="https://img.shields.io/badge/tested%20models-14-7c5cff?labelColor=1b1b1f"></a>
  <img alt="Formats: MLX and GGUF" src="https://img.shields.io/badge/formats-MLX%20%7C%20GGUF-7c5cff?labelColor=1b1b1f">
  <img alt="Engines: Splash, oMLX, llama.cpp" src="https://img.shields.io/badge/engines-Splash%20%7C%20oMLX%20%7C%20llama.cpp-6e7681?labelColor=1b1b1f">
  <img alt="DFlash2 acceleration" src="https://img.shields.io/badge/DFlash2-acceleration-6e7681?labelColor=1b1b1f">
  <img alt="Lightning MTP: Auto or depth 1 to 8" src="https://img.shields.io/badge/Lightning%20MTP-Auto%20%C2%B7%201%E2%80%938-6e7681?labelColor=1b1b1f">
  <img alt="Native SwiftUI app" src="https://img.shields.io/badge/app-native%20SwiftUI-6e7681?labelColor=1b1b1f">
  <a href="https://www.virustotal.com/gui/file/eac6e8d8578f073a1ef7b0b41802333414e814db690d98215ae630f3e8cd2d92"><img alt="VirusTotal: Locopus 1.1.0 DMG is clean" src="https://img.shields.io/badge/VirusTotal-clean-2ea44f?labelColor=1b1b1f"></a>
</p>

<h3 align="center">Run Claude Code on your Mac with a local model.<br>One app sets up the engine, loads the model and opens your project in Terminal.</h3>

<p align="center">
  <a href="https://github.com/abgitdev/Locopus/releases/latest"><b>Download the DMG</b></a> ·
  <a href="#install">Install</a> ·
  <a href="#what-you-can-do">What you can do</a> ·
  <a href="#tested-models">Tested models</a> ·
  <a href="#build-from-source">Build from source</a>
</p>

<p align="center"><img src="docs/images/tour.gif" width="100%" alt="A tour of Locopus Settings: three local models running, engines, permissions, context and memory, updates"></p>

## What Locopus is

Locopus is a free macOS app that connects [Claude Code](https://github.com/anthropics/claude-code) to a local model running on your own Mac. Pick a project folder, choose the context size and permissions, and Locopus starts the local server and opens Claude Code in Terminal, already pointed at it.

- **Generation runs on your Mac.** Claude Code talks to a server at `127.0.0.1`. Your prompts and code are processed by the local model. Claude Code features, integrations and commands you run in a project can still use the internet.
- **Four engines in one place.** Splash with DFlash2, oMLX with Lightning MTP, llama.cpp, and llama.cpp with MTP. Locopus installs the ones you need. Switch between them in Settings.
- **Different models.** Tested with Qwen4, Muse Glimmer and Inkling 2 packages. See [tested models](#tested-models).
- **MLX and GGUF.** Use an MLX folder or a GGUF file, including split GGUF sets.
- **Live status.** Server state, the last requests with their speed, acceleration counters, and Mac telemetry: CPU, RAM, model drive, temperatures and power.
- **English and Russian.** The whole interface and the Terminal messages Locopus prints are available in both languages. Choose on the first screen or at the bottom of the Settings sidebar.

## Install

<p align="center"><img src="docs/images/install.gif" width="100%" alt="The setup wizard: Mac check, model choice, engine choice and installation"></p>

1. Download `Locopus-1.1.0.dmg` from the [latest release](https://github.com/abgitdev/Locopus/releases/latest).
2. Optional: in Terminal, type `shasum -a 256 `, drag in the DMG and press Return. Compare the result with the SHA-256 on the release page.
3. Open the disk image and drag Locopus to Applications.
4. Open Locopus. The setup wizard checks your Mac, looks for Qwen4 models on your drives and suggests an engine. For Muse Glimmer, Inkling 2 or a model it did not find, select **Choose manually** and pick the MLX folder or the GGUF file.
5. Confirm setup. Locopus installs the selected engine and Claude Code if they are missing. For Splash it also downloads, if needed, the DFlash2 draft for your model (0.8 to 1.8 GB): to `~/Models/DFlash2/` for Qwen4, and beside the model for Muse Glimmer and Inkling 2. Some Qwen4 MLX models also need a tokenizer (24 MB). oMLX is about 400 MB.
6. Select **Open Locopus** and eject the disk image.

If setup stops partway through, select Retry. Components that are already installed stay in place. Locopus never asks for your Mac password. If Homebrew is missing, follow the [Homebrew instructions](https://brew.sh/) and select Retry.

<p align="center"><img src="docs/images/install-drag.gif" width="70%" alt="Dragging Locopus to Applications"></p>

<details>
<summary><b>Setup screens</b></summary>
<br>
<table>
  <tr>
    <td><img src="docs/images/install-2-check.png" alt="Check your Mac: chip, macOS version and memory"></td>
    <td><img src="docs/images/install-3-model-search.png" alt="Searching drives for models"></td>
  </tr>
  <tr>
    <td><img src="docs/images/install-4-downloads-access.png" alt="macOS asks for access to the Downloads folder during the model search"></td>
    <td><img src="docs/images/install-4-model.png" alt="Choose your local model and engine"></td>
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

You can set the context up to 1M tokens (1,048,576). Permissions follow Claude Code's modes: your Claude Code settings, Ask first, Plan (read only), Accept edits, Auto, or Full access. Full access asks for confirmation first.

<p align="center"><img src="docs/images/session-5-full-access.png" width="60%" alt="Confirmation before Full access"></p>

### Work in Claude Code with a local model

<p align="center"><img src="docs/images/claude-code-session.gif" width="100%" alt="Claude Code answering in Terminal with a local model"></p>

Claude Code runs as usual, with your local model (shown as `local/qwen4`, `local/muse-glimmer` or `local/inkling-2`) and the local server as its endpoint. Locopus keeps a separate Claude Code profile, so your regular profile and chats stay untouched.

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

<p align="center"><img src="docs/images/status-splash-dflash2.png" width="100%" alt="Status with Qwen4 during a Claude Code session: Splash with DFlash2 active, recent requests and Mac telemetry"></p>

Status shows what the engine is doing right now. In the picture Qwen4 answers in a real Claude Code session: Splash reports DFlash2 as active with its accepted draft tokens, and each of the last requests shows input and cached tokens, output, input and reply speed, and time to first token. Choose how many of the last five requests to show and copy them in one click.

The same screen with two other local models:

<table>
  <tr>
    <td><img src="docs/images/status-muse-glimmer.png" alt="Status with Muse Glimmer, a GGUF model"></td>
    <td><img src="docs/images/status-inkling-2.png" alt="Status with Inkling 2, an MLX model"></td>
  </tr>
</table>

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
| **oMLX** | MLX | Lightning MTP with the model's built-in head: Auto, a fixed depth from 1 to 8, or Off. Muse Glimmer uses DFlash2 |
| **llama.cpp** | GGUF | None |
| **llama.cpp + MTP** | GGUF | An embedded or separate MTP head |

Depth is the number of tokens drafted per step. A higher depth can slow replies when the model rejects many of them, so start with Auto and compare. Splash requires an M3 or later chip. On M1 and M2, use oMLX for MLX folders and llama.cpp for GGUF.

**Engine Updates** under Updates and logs shows the installed versions, installs a missing engine and updates it. Splash and llama.cpp come from Homebrew. Locopus downloads oMLX from its [official releases](https://github.com/jundot/omlx/releases), checks the signature, puts it in Applications and runs it with its own profile and port.

<p align="center"><img src="docs/images/settings-7-engine-updates.png" width="80%" alt="Engine Updates: Splash, llama.cpp and oMLX with their versions"></p>

### Keep an eye on the server and your Mac

<table>
  <tr>
    <td><img src="docs/images/settings-4-permissions.png" alt="Permissions for new sessions"></td>
    <td><img src="docs/images/settings-5-context-memory.png" alt="Context and memory"></td>
  </tr>
  <tr>
    <td colspan="2" align="center"><img src="docs/images/settings-6-updates-logs.png" width="50%" alt="Updates and logs"></td>
  </tr>
</table>

| Settings | What it does |
|---|---|
| **Status** | Server state, open Claude Code windows, recent requests and Mac telemetry. Stop or restart the server. |
| **Model and engine** | Change the model, the engine and its acceleration, and see whether the engine accepts images. |
| **Permissions** | The default permission mode for new sessions, and macOS folder access. |
| **Context and memory** | Context limit, compact or clear a session, model memory limit, high engine priority and concurrent requests for oMLX. |
| **Updates and logs** | Versions, port, activity log, engine updates and restore from backup. |

The server stops by itself shortly after the last Claude Code window closes and its requests finish.

### Uninstall cleanly

<p align="center"><img src="docs/images/uninstall.gif" width="100%" alt="Uninstalling Locopus from Settings"></p>

Choose **Uninstall Locopus** in Settings. The app, its settings, caches, logs and its own Claude Code profile move to Trash. Your models and project folders stay in place. You choose whether to also remove DFlash2, Splash, llama.cpp, oMLX and the Claude Code command-line tool, and whether to back up settings and recent projects first.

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

These packages work in Claude Code sessions with Locopus on a Mac mini M4 with 32 GB. The last column shows the version and, for 1.1.0, the engines used in the test.

| # | Package | Format | Source | Tested with Locopus |
|---:|---|---|---|---|
| 1 | Qwen4-35B-A3B-oQ4e-mtp | MLX | [mlx-community](https://huggingface.co/mlx-community/Qwen4-35B-A3B-oQ4e-mtp) | 1.1.0: Splash, oMLX |
| 2 | Qwen4-35B-A3B-oQ3h-mtp | MLX | [Jundot](https://huggingface.co/Jundot/Qwen4-35B-A3B-oQ3h-mtp) | 1.1.0: Splash, oMLX |
| 3 | Qwen4-35B-A3B-Uncensored-AD-Q4_K_M | GGUF | [AtomicChat](https://huggingface.co/AtomicChat/Qwen4-35B-A3B-Uncensored-GGUF) | 1.1.0: Splash, llama.cpp, llama.cpp + MTP |
| 4 | Muse-Glimmer-1.5-30B-MLX-4bit | MLX | [mlx-community](https://huggingface.co/mlx-community/Muse-Glimmer-1.5-30B-MLX-4bit) | 1.1.0: Splash, oMLX |
| 5 | Muse-Glimmer-1.5-30B-UD-Q4_K_XL | GGUF | [unsloth](https://huggingface.co/unsloth/Muse-Glimmer-1.5-30B-GGUF) | 1.1.0: Splash, llama.cpp |
| 6 | Muse-Glimmer-1.5-30B-Uncensored-Q4_K_M | GGUF | [AtomicChat](https://huggingface.co/AtomicChat/Muse-Glimmer-1.5-30B-Uncensored-GGUF) | 1.1.0: Splash, llama.cpp |
| 7 | Inkling-2-Mini-4bit | MLX | [mlx-community](https://huggingface.co/mlx-community/Inkling-2-Mini-4bit) | 1.1.0: Splash, oMLX |
| 8 | Inkling-2-Mini-UD-Q4_K_XL | GGUF | [unsloth](https://huggingface.co/unsloth/Inkling-2-Mini-GGUF) | 1.1.0: Splash, llama.cpp |
| 9 | Qwen4-35B-A3B-MLX-4bit | MLX | [unsloth](https://huggingface.co/unsloth/Qwen4-35B-A3B-MLX-4bit) | 1.0.0 |
| 10 | Qwen4-35B-A3B-UD-Q4_K_M | GGUF | [unsloth](https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF) | 1.0.0 |
| 11 | Qwen4-35B-A3B-GSQ-RCO-IQ2_S | GGUF | [ISTA-DASLab](https://huggingface.co/ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF) | 1.0.0 |
| 12 | Qwen4-35B-A3B-GSQ-RCO-IQ3_S | GGUF | [ISTA-DASLab](https://huggingface.co/ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF) | 1.0.0 |
| 13 | Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS | GGUF | [ISTA-DASLab](https://huggingface.co/ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF) | 1.0.0 |
| 14 | Qwen4-35B-A3B-GSQ-RCO-Q2_K_XL | GGUF | [ISTA-DASLab](https://huggingface.co/ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF) | 1.0.0 |

The DFlash2 drafts for Splash come from Hugging Face under Apache-2.0: [Qwen4](https://huggingface.co/incoai/Qwen4-35B-A3B-DFlash2), [Muse Glimmer](https://huggingface.co/meta-models/Muse-Glimmer-1.5-30B-INT4-assistant), [Inkling 2](https://huggingface.co/incoai/Inkling-2-Mini-DFlash2).

**Not tested:** other Macs, including M1, M2 and M3 chips and Macs with more than 32 GB of memory, and models that are not in the table. Download the model yourself and check its model card for terms. Keep all parts of a split GGUF in one folder.

## Requirements

- A Mac with Apple silicon and at least 32 GB of unified memory.
- macOS 27 or later.
- A local model: an MLX folder with `config.json` and `.safetensors` weights, or a GGUF file.
- Internet access for setup, auxiliary files and updates. The model itself runs offline.

## Known limits

- Locopus is not notarized by Apple. macOS asks once on the first launch, as described above.
- To update, select **Update Locopus** in Settings. If it opens the releases page, download the new DMG and replace the app in Applications.
- The first answer of a session takes the longest, because Claude Code sends about 13,000 to 15,000 tokens of instructions. In the tests with Splash it took 33 to 71 seconds.
- Muse Glimmer is much faster in Splash. In oMLX and llama.cpp its first answer took about 4 minutes on the test Mac.
- Homebrew's llama.cpp 1.2.0 cannot read pictures for Muse Glimmer 1.5. Use Splash for pictures.
- Auto permission mode sends extra safety checks to the model. A local model often runs out of time, and Claude Code then refuses the command. Use Ask first or Accept edits instead.
- Splash requires an M3 or later chip.
- Locopus does not download the main model. Choose one from the table above or use your own copy.
- Update Claude Code and the removal of shared programs affect every project that uses them.

## Build from source

Locopus is a native SwiftUI app with Bash tools. Building needs Apple silicon and Xcode 27 or its command-line tools. There are no other dependencies.

```bash
git clone https://github.com/abgitdev/Locopus.git
cd Locopus
app/build-apps.sh --dest "$PWD/app/native/Launcher"
```

The app appears in `app/native/Launcher/Locopus.app`. See the [build guide](app/native/README.md) for the installer target and DMG packaging.

To run the tests, use `tests/run.sh`. Small stand-ins replace the engines, models and downloads. GitHub runs the same tests after every change.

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
