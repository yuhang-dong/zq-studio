<p align="center"><a href="https://yuhang-dong.github.io/zq-studio/zh-Hans/"><img width="88" alt="ZQStudio" src="Resources/ZQStudio.svg"></a></p>

<h1 align="center">ZQStudio</h1>

<p align="center"><a href="README.md">English</a> · <strong>简体中文</strong> · <a href="README.zh-Hant.md">繁體中文</a> · <a href="README.ja.md">日本語</a> · <a href="README.ru.md">Русский</a></p>

<p align="center"><a href="https://yuhang-dong.github.io/zq-studio/zh-Hans/#listen">试听六段样音</a> · <a href="https://github.com/yuhang-dong/zq-studio/releases/download/v0.1.1/ZQStudio-0.1.1-macos-arm64.zip">下载 Mac 版</a> · <a href="Docs/MCP.md">MCP 指南</a></p>

<p align="center">v0.1.1 · ZIP 19.1 MB · 已使用 Developer ID 签名并通过 Apple 公证 · <a href="https://github.com/yuhang-dong/zq-studio/releases/download/v0.1.1/ZQStudio-0.1.1-macos-arm64.zip.sha256">SHA-256</a></p>

**在 Apple 芯片 Mac 上为视频配音。** 让 Codex、Claude Code 等个人 Agent 写旁白、设计音色、合成音频。你在原生 macOS 窗口里试听、挑选、改几个字、调整停顿和批注。剪辑项目和时间线留在 Editroom 等剪辑软件里。

ZQStudio 使用 Swift、MLX 和 Metal 在本机运行 Qwen3-TTS。界面提供简体中文、繁体中文、英文、日文和俄文，配音可选**普通话和英语**。文案由 Agent 创作，当前版本聚焦语音合成与审听。

## 第一次配音

1. 需要搭载 Apple 芯片、运行 macOS 15 或更高版本的 Mac。[下载发行版](https://github.com/yuhang-dong/zq-studio/releases)，解压后先把 `ZQStudio.app` 移到「应用程序」，再配置 Agent。
2. 首次启动时选择 Codex 或 Claude Code。ZQStudio 通过已安装的命令行程序为当前用户注册本地 MCP 服务。下载推荐的两款模型。以后可按 `⌘,` 进入「Agent 接入」或「本地模型」。
3. 如果工具没有出现，重新打开对应的 Agent。模型就绪后，把下面的指令发给它。

> 用 ZQStudio 为一条耳机广告写四句中文旁白。先用同一句话试三种音色，分别是温暖亲切的女声、清透自然的女声和低沉有磁性的男声。打开审听窗口，等我选完再保存音色并合成整段。第一句后停顿 400 毫秒。

播放样音不会改变选择。点击卡片选定音色，再存入音色库。选中文字可添加批注，点蓝色标记可以改停顿。也可以在文案中写 `[pause=400]`，在前一段后插入 400 毫秒静音。支持单句重录、版本对比和导出单声道 24 kHz PCM WAV。「确认配音」只记录你已审听当前版本，不会自动发布或导入剪辑软件。

「已配置」表示已核对客户端的注册项。批注保存在本机，Agent 可通过 `get_review` 查询，或用 `wait_for_review` 等待变化。没有等待请求时，在原对话说「按我刚才的批注改一下」。

## 本地模型

| ID | Qwen3-TTS | 标称大小 |
| --- | --- | --- |
| `voice-design` | VoiceDesign 1.7B BF16 · 根据描述设计音色 | 4.52 GB |
| `base` | Base 1.7B BF16 · 用已存音色朗读新文案 | 4.54 GB |
| `base-light` | Base 0.6B 8-bit · 轻量版音色复用 | 1.99 GB |

首装推荐前两款。在支持硬链接的本地卷上，共用文件只需保存一次，合计约 **8.38 GB**。模型从 Hugging Face 单独下载，按固定版本校验 SHA-256，实际加载成功后才启用。暂停保留可续传内容，取消会清除未完成的下载。删除模型会保留音色、批注和录音。

数据默认位于 `~/Library/Application Support/ZQStudio/`。备份时请同时保留 SQLite 数据库和 `Audio/`。可将 `ZQSTUDIO_HOME` 设为另一个绝对路径，隔离开发或验证数据。接入的 Agent 可以通过 MCP 读取文案、批注及音频路径，并可能按自身设置使用云服务。

## 接入其他 MCP 客户端

使用本地 stdio 服务。如果应用不在「应用程序」，请相应调整路径。关闭窗口或断开客户端后，已提交的后台任务仍可继续。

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

## 构建与验证

需要完整的 Xcode、Swift 6.3 和 Metal 工具链。缺少 Metal 编译器时运行 `xcodebuild -downloadComponent MetalToolchain`。本地开发构建使用临时签名。

```sh
git clone https://github.com/yuhang-dong/zq-studio.git
cd zq-studio
bash Scripts/build-app.sh
open dist/ZQStudio.app
```

前两条验证命令无需模型。最后一条需要两款推荐模型、APFS 卷和可用的 Metal 设备。验证会在独立目录中使用模型副本，不会改动个人音色库。

```sh
swift test -c release --disable-automatic-resolution -j 6
python3 Scripts/verify-mcp.py
python3 Scripts/verify-mcp.py --live
```

已安装两个 Agent 的 CLI 时，可在 Swift 测试命令前加 `ZQSTUDIO_TEST_AGENTS=1`，使用临时目录测试真实注册流程。自定义模型位置可通过 `--models /绝对路径/Models` 指定。

[本机验收记录](Docs/Validation.md) · [签名与发布](Docs/Distribution.md) · [依赖和致谢](Docs/Attribution.md)
