<p align="center"><a href="https://yuhang-dong.github.io/zq-studio/zh-Hant/"><img width="88" alt="ZQStudio" src="Resources/ZQStudio.svg"></a></p>

<h1 align="center">ZQStudio</h1>

<p align="center"><a href="README.md">English</a> · <a href="README.zh-Hans.md">简体中文</a> · <strong>繁體中文</strong> · <a href="README.ja.md">日本語</a> · <a href="README.ru.md">Русский</a></p>

<p align="center"><a href="https://yuhang-dong.github.io/zq-studio/zh-Hant/#listen">試聽六段樣音</a> · <a href="https://github.com/yuhang-dong/zq-studio/releases/download/v0.1.1/ZQStudio-0.1.1-macos-arm64.zip">下載 Mac 版</a> · <a href="Docs/MCP.md">MCP 指南</a></p>

<p align="center">v0.1.1 · ZIP 19.1 MB · 已使用 Developer ID 簽署並通過 Apple 公證 · <a href="https://github.com/yuhang-dong/zq-studio/releases/download/v0.1.1/ZQStudio-0.1.1-macos-arm64.zip.sha256">SHA-256</a></p>

**在搭載 Apple 晶片的 Mac 上為影片配音。** 讓 Codex、Claude Code 等個人 Agent 撰寫旁白、設計音色、合成語音。你在原生 macOS 視窗裡試聽、挑選、修改文字、調整停頓和新增批註。剪輯專案與時間軸留在 Editroom 等剪輯軟體裡。

ZQStudio 使用 Swift、MLX 和 Metal 在本機執行 Qwen3-TTS。介面提供繁體中文、簡體中文、英文、日文和俄文，配音可選**華語和英語**。文案由 Agent 撰寫，目前版本專注於語音合成與試聽。

## 第一次配音

1. 需要搭載 Apple 晶片、執行 macOS 15 或更新版本的 Mac。[下載發行版](https://github.com/yuhang-dong/zq-studio/releases)，解壓縮後先把 `ZQStudio.app` 移至「應用程式」，再設定 Agent。
2. 初次開啟時選擇 Codex 或 Claude Code。ZQStudio 會透過已安裝的命令列工具為目前使用者註冊本機 MCP 服務。下載建議的兩款模型。日後可按 `⌘,` 前往「Agent 接入」或「本機模型」。
3. 若未顯示工具，請重新開啟對應的 Agent。模型就緒後，傳送以下指令。

> 用 ZQStudio 為一支耳機廣告寫四句中文旁白。先用同一句話試三種音色，分別是溫暖親切的女聲、清透自然的女聲和低沉有磁性的男聲。開啟試聽視窗，等我選完再儲存音色並合成整段。第一句後停頓 400 毫秒。

播放樣音不會改變選擇。點選卡片決定音色，再存入音色庫。選取文字可新增批註，點藍色標記可以改停頓。文案中的 `[pause=400]` 會在前段之後插入 400 毫秒的靜音。支援單句重錄、新舊版本比較及匯出單聲道 24 kHz PCM WAV。「確認配音」只記錄你已審聽目前版本，不會自動發佈或匯入剪輯軟體。

「已設定」表示已核對用戶端的註冊項目。批註保存在本機，Agent 可透過 `get_review` 查詢，或用 `wait_for_review` 等待變更。若 Agent 已停止等待，在原對話中說「請依照剛才的批註修改」。

## 本機模型

| ID | Qwen3-TTS | 標稱大小 |
| --- | --- | --- |
| `voice-design` | VoiceDesign 1.7B BF16 · 依描述設計音色 | 4.52 GB |
| `base` | Base 1.7B BF16 · 用已儲存的音色朗讀新文案 | 4.54 GB |
| `base-light` | Base 0.6B 8-bit · 輕量版音色重用 | 1.99 GB |

初次安裝建議選前兩款。在支援硬連結的本機卷宗上，共用檔案只需儲存一份，合計約 **8.38 GB**。模型從 Hugging Face 另外下載，依固定版本檢查 SHA-256，成功載入後才會啟用。暫停可保留進度，取消會清除未完成的下載。刪除模型會保留音色、批註和錄音。

預設資料位於 `~/Library/Application Support/ZQStudio/`。備份時請同時保留 SQLite 資料庫和 `Audio/`。可使用 `ZQSTUDIO_HOME` 指定其他絕對路徑以隔離資料。連接的 Agent 可以透過 MCP 讀取文案、批註及音訊路徑，並可能依自身設定使用雲端服務。

## 連接其他 MCP 用戶端

使用本機 stdio 服務。若 App 不在「應用程式」，請調整路徑。關閉視窗或中斷用戶端連線後，已提交的背景任務仍可繼續。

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

## 建置與驗證

需要完整的 Xcode、Swift 6.3 和 Metal 工具鏈。缺少 Metal 編譯器時可執行 `xcodebuild -downloadComponent MetalToolchain`。本機開發建置使用臨時簽署。

```sh
git clone https://github.com/yuhang-dong/zq-studio.git
cd zq-studio
bash Scripts/build-app.sh
open dist/ZQStudio.app
```

前兩個驗證指令無需模型。最後一個需要兩款建議模型、APFS 卷宗和可用的 Metal 裝置。驗證會在獨立目錄使用模型副本，不會更動個人音色庫。

```sh
swift test -c release --disable-automatic-resolution -j 6
python3 Scripts/verify-mcp.py
python3 Scripts/verify-mcp.py --live
```

已安裝兩個 Agent 的命令列工具時，可在 Swift 測試指令前加上 `ZQSTUDIO_TEST_AGENTS=1`，使用暫存目錄測試實際註冊流程。自訂模型路徑可用 `--models /絕對路徑/Models` 指定。

[本機驗收紀錄](Docs/Validation.md) · [簽署與發佈](Docs/Distribution.md) · [相依套件與致謝](Docs/Attribution.md)
