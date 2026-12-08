# Watch_Dogs for macOS

Play the PS4 version of **Watch_Dogs** natively on Apple Silicon Macs. The game's PS4 code is
recompiled ahead of time to ARM64 with [PS4Recomp](https://github.com/wie-project/PS4Recomp), and
its graphics run on Metal. There is no emulator, virtual machine or Rosetta.

This repository contains **no game files**. You bring your own legally obtained, decrypted PS4
dump, and the launcher builds the game on your Mac from it.

## What's here

| Path | What it is |
| --- | --- |
| `launcher/` | **Watch_Dogs Launcher**, a native macOS app that checks your Mac, builds the game and launches it with your settings |
| `scripts/build.sh` | The build itself (the launcher runs it; you can also run it in Terminal) |
| `patches/` | Our changes on top of PS4Recomp: Watch_Dogs fixes for rendering, timing, audio, frame pacing and windowing |
| `versions.txt` | Game versions that have been tested |
| `tools/` | Helper that turns macOS Game Mode off for the game app |

## Requirements

- A Mac with **Apple Silicon** (M1 or newer). Intel Macs are not supported.
- **macOS 15** or newer. **macOS 26+** is recommended, for Metal 4.
- **16 GB of memory** recommended.
- About **6 GB** of free disk space **on the internal drive** for the build. The game runs its
  200+ MB of code from the build folder, and an external (USB) drive makes it stutter. The game
  dump can stay on an external drive.
- **Xcode Command Line Tools**: `xcode-select --install`
- **[Homebrew](https://brew.sh)** with the build tools:
  ```bash
  brew install git go cmake ninja freetype ffmpeg
  ```
- A **decrypted PS4 dump of Watch_Dogs**: the extracted game folder holding `eboot.bin` and
  `sce_sys/param.sfo`. PS4Recomp's README links tools that extract PKG files on macOS.

### Game versions

| Title ID | Version | Region | Status |
| --- | --- | --- | --- |
| CUSA00021 | 01.00 | US (digital) | ✅ Tested: plays from start to free roam |
| anything else | | | ⚠️ Untested: the launcher lets you try, with a warning |

If you get another version working (or not), please open an issue with your title ID, version
and the launcher's log, so it can be added to `versions.txt`.

## Getting started

1. Build the launcher:
   ```bash
   git clone https://github.com/zitounao/Watch_Dogs_MacOs.git
   cd Watch_Dogs_MacOs
   ./launcher/build.sh
   open "launcher/build/Watch_Dogs Launcher.app"
   ```
2. In the launcher:
   - **Requirements**: anything missing gets a *Copy install command* button. Paste the command into Terminal.
   - **Game dump**: choose your extracted `CUSAxxxxx` folder. The launcher shows the version and whether it has been tested.
   - **Build game**: the first build fetches PS4Recomp, applies the patches and recompiles the game. This takes 15–60 minutes depending on your Mac.
   - **Play**.

### Launcher settings

| Setting | What it does |
| --- | --- |
| Display | Windowed, borderless fullscreen, or a macOS fullscreen Space |
| Frame rate cap | 60 fps, or the PS4's own 30 fps |
| Graphics | Metal 4 (macOS 26+) or Metal 3 |
| Texture cache | GPU texture memory budget. 1536 MB suits 16 GB Macs; lower it if memory runs out on long drives |
| MetalFX / FPS counter / vibration | Shared with the in-game settings window (**⌘,** while playing) |
| Folders | Where the build, shader cache, saves and settings, and logs go |

The first sessions stutter while PS4 shaders are translated and compiled as they appear. It fades
as the shader cache fills (a few sessions). Each build has its own translation cache and removes
other builds' caches, so switching between two builds of the game restarts the warm-up.

### Building without the launcher

```bash
scripts/build.sh --dump /path/to/CUSA00021 --out ~/WatchDogsBuild
PS4_APP_DIR=/path/to/CUSA00021 ~/WatchDogsBuild/game/eboot.app/Contents/MacOS/eboot
```

Useful environment variables: `PS4_FLIP_RATE=0|1` (60 or 30 fps cap), `PS4_GNM_METAL=3|4`,
`PS4_BORDERLESS=1`, `PS4_FULLSCREEN=1`, `PS4_WINDOW_SIZE=1600x900`,
`PS4_GNM_TEX_CACHE_MB=1536`, `PS4RECOMP_CACHE_DIR`, `PS4RECOMP_DATA_DIR`.

## Known issues

- On battery, macOS **Game Mode** can halve the frame rate. The build turns Game Mode off for the
  game app. If it comes back, use borderless fullscreen instead of macOS fullscreen.
- **PSN** features are unavailable. The "signed out" error on launch is suppressed.
- In busy city areas, expect roughly 27–45 fps on an M4 with the 60 fps cap.

## What the patches fix

Compared with upstream PS4Recomp at commit `a6173ba`:

- **Outline glitch** on plants, fences, weapons and characters: a texture-cache format alias
  (the post-effect mask is written as RGB10A2 over the BGRA8 material target).
- **Game speed**: the TSC rate follows the console mode, so the game no longer runs 1.33x fast
  with audio ahead.
- **Frame pacing** on ProMotion displays at the 30 fps cap. Optional 60 fps cap.
- PSN signed-out dialog, borderless/fullscreen/window-size options, a crash on corrupt ATRAC9
  frames, and missing gcn-recompiler features the renderer needs.

## Credits and licence

- [PS4Recomp](https://github.com/wie-project/PS4Recomp): the recompiler and runtime this builds on.
- [shadPS4](https://github.com/shadps4-emu/shadPS4): the shader recompiler and much of the PS4 knowledge behind it.
- [LibAtrac9](https://github.com/shadps4-emu/ext-LibAtrac9), [SPIRV-Cross](https://github.com/KhronosGroup/SPIRV-Cross), [minimp3](https://github.com/lieff/minimp3).

Licensed under the **GNU GPL v2** (see `LICENSE`), like PS4Recomp.

Watch_Dogs is a trademark of Ubisoft Entertainment. This project is not affiliated with or
endorsed by Ubisoft or Sony Interactive Entertainment. You must own the game. Do not share game
files or builds made from them.
