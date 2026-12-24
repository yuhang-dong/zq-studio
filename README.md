<p align="center"><a href="https://yuhang-dong.github.io/zq-studio/"><img width="88" alt="ZQStudio" src="Resources/ZQStudio.svg"></a></p>

<h1 align="center">ZQStudio</h1>

<p align="center"><strong>English</strong> · <a href="README.zh-Hans.md">简体中文</a> · <a href="README.zh-Hant.md">繁體中文</a> · <a href="README.ja.md">日本語</a> · <a href="README.ru.md">Русский</a></p>

<p align="center"><a href="https://yuhang-dong.github.io/zq-studio/#listen">Listen to six samples</a> · <a href="https://github.com/yuhang-dong/zq-studio/releases/download/v0.1.1/ZQStudio-0.1.1-macos-arm64.zip">Download for Mac</a> · <a href="Docs/MCP.en.md">MCP guide</a></p>

<p align="center">v0.1.1 · 19.1 MB ZIP · Signed with Developer ID and notarized by Apple · <a href="https://github.com/yuhang-dong/zq-studio/releases/download/v0.1.1/ZQStudio-0.1.1-macos-arm64.zip.sha256">SHA-256</a></p>

**Local voiceovers for video on Apple silicon.** Ask Codex or Claude Code to write narration, design voices and produce a WAV. Use the native Mac app to compare reads, edit a line, adjust pauses and leave comments. Your edit and timeline stay in your video editor.

ZQStudio runs Qwen3-TTS locally through Swift, MLX and Metal. The interface is available in English, Simplified and Traditional Chinese, Japanese and Russian. Speech is available in **English and Mandarin**. Your agent writes the script. This release focuses on speech synthesis and review.

## Make your first voiceover

1. Use a Mac with Apple silicon running macOS 15 or later. [Get the release](https://github.com/yuhang-dong/zq-studio/releases), unzip it and move `ZQStudio.app` to Applications before configuring an agent.
2. Choose Codex or Claude Code on first launch. ZQStudio uses the installed CLI to register a local MCP server for your user. Download the two recommended models. You can revisit both choices in Settings with `⌘,`.
3. Reopen your agent if the tools do not appear. Try this prompt once the downloads finish.

> Use ZQStudio to write a four-line English voiceover for a headphone ad. Use language=english. Try a warm female voice, a clear airy female voice and a deep male voice on the same line. Open the review and wait for my choice. Then save the selected voice and generate the full take with a 400 ms pause after the first line.

Play a sample without changing your selection, then click a voice card to choose it. Use `[pause=400]` after text to add 400 ms of silence. Select words to comment on them. You can regenerate one line, compare versions and export mono 24 kHz PCM WAV. Approval records the reviewed take. It does not publish or import anything.

A configured client has a verified registration. Comments stay in the review until your agent calls `get_review` or waits with `wait_for_review`. If it has stopped waiting, tell it to check your notes in the same conversation.

## Local models

| ID | Qwen3-TTS | Download size |
| --- | --- | --- |
| `voice-design` | VoiceDesign 1.7B BF16 · Design voices from descriptions | 4.52 GB |
| `base` | Base 1.7B BF16 · Read new scripts with a saved voice | 4.54 GB |
| `base-light` | Base 0.6B 8-bit · Smaller alternative for saved voices | 1.99 GB |

The first two models use about **8.38 GB** together on a volume that can share identical files. Weights are downloaded separately from pinned Hugging Face revisions. ZQStudio checks SHA-256 digests and loads each model before marking it ready. Pause to keep partial downloads, or cancel to discard them. Removing a model preserves voices and recordings.

Audio, scripts, comments and the SQLite database live under `~/Library/Application Support/ZQStudio/`. Keep the database and `Audio/` together when backing up. `ZQSTUDIO_HOME` selects a separate absolute data directory. Connected agents can read content over MCP and may use cloud services under their own settings.

## Other MCP clients

Use a local stdio connection. Adjust the executable path if you moved the app. The worker continues after the window closes or a client disconnects.

```json
{
  "mcpServers": {
    "zqstudio": {
      "command": "/Applications/ZQStudio.app/Contents/MacOS/zqstudio-mcp",
      "args": []
    }
  }
}
```

## Build and test

Use the full Xcode toolchain with Swift 6.3 and Metal. Install the Metal component with `xcodebuild -downloadComponent MetalToolchain` if needed. Development builds use local ad hoc signing.

```sh
git clone https://github.com/yuhang-dong/zq-studio.git
cd zq-studio
bash Scripts/build-app.sh
open dist/ZQStudio.app
```

The first two checks use no model weights. The final check requires both recommended models, an APFS volume and a working Metal device. It clones model files temporarily and uses an isolated library.

```sh
swift test -c release --disable-automatic-resolution -j 6
python3 Scripts/verify-mcp.py
python3 Scripts/verify-mcp.py --live
```

For real registration tests, install both agent CLIs and run the Swift tests with `ZQSTUDIO_TEST_AGENTS=1`. They use temporary client homes. Set `--models /absolute/path/to/Models` for a non-default model location.

[Hardware validation (中文)](Docs/Validation.md) · [Release process](Docs/Distribution.md) · [Dependencies and credits](Docs/Attribution.md)
