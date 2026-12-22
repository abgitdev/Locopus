# Locopus 1.1.0

- Run Muse Glimmer 1.5 30B and Inkling 2 Mini besides Qwen4, each with its own DFlash2 draft in Splash.
- Locopus and Claude Code show the name of the model that is running.
- Install and update oMLX from Locopus. Muse Glimmer uses DFlash2 there.
- Engine Updates shows installed and latest versions and installs a missing engine.
- High engine priority in Context and memory asks macOS to treat the model as the foreground app.
- The model memory limit follows the memory of your Mac.
- Claude Code no longer starts in Auto permission mode unless you choose it.
- Fixed: Splash updates did not finish, uninstalling needed the model drive, and a refused removal gave no reason.
- Less work in the background and a disk image half the size.

# Locopus 1.0.0

First public release for Apple silicon.

- Launch Claude Code with a local Qwen4 model in a selected project folder.
- Choose Splash with DFlash2, oMLX with optional Lightning MTP, or llama.cpp with or without MTP.
- Configure context, memory, permissions and concurrent requests.
- Inspect response timing, acceleration status and Mac resource use.
- Set up and manage sessions in English or Russian.
