<p align="center"><a href="https://yuhang-dong.github.io/zq-studio/ja/"><img width="88" alt="ZQStudio" src="Resources/ZQStudio.svg"></a></p>

<h1 align="center">ZQStudio</h1>

<p align="center"><a href="README.md">English</a> · <a href="README.zh-Hans.md">简体中文</a> · <a href="README.zh-Hant.md">繁體中文</a> · <strong>日本語</strong> · <a href="README.ru.md">Русский</a></p>

<p align="center"><a href="https://yuhang-dong.github.io/zq-studio/ja/#listen">6 つの声を聴く</a> · <a href="https://github.com/yuhang-dong/zq-studio/releases/download/v0.1.1/ZQStudio-0.1.1-macos-arm64.zip">Mac 版をダウンロード</a> · <a href="Docs/MCP.en.md">MCP ガイド</a></p>

<p align="center">v0.1.1 · ZIP 19.1 MB · Developer ID で署名し、Apple の公証を取得済み · <a href="https://github.com/yuhang-dong/zq-studio/releases/download/v0.1.1/ZQStudio-0.1.1-macos-arm64.zip.sha256">SHA-256</a></p>

**Apple シリコン搭載 Mac で動画にナレーションを。** Codex や Claude Code に原稿と声の作成を依頼し、音声を生成します。Mac のアプリでは声を聴き比べ、言葉や間を直して、コメントを残せます。プロジェクトとタイムラインは普段の動画編集ツールで管理します。

ZQStudio は Swift、MLX、Metal を使って Qwen3-TTS をローカルで実行します。画面は日本語、英語、中国語（簡体字・繁体字）、ロシア語に対応。読み上げは**英語と中国語（普通話）**から選べます。原稿作成はエージェントに任せ、ZQStudio で音声を生成して確認します。

## 最初のナレーション

1. Apple シリコン搭載 Mac と macOS 15 以降が必要です。[配布版を入手](https://github.com/yuhang-dong/zq-studio/releases)して解凍し、`ZQStudio.app` をアプリケーションフォルダへ移動してから設定してください。
2. 初回起動時に Codex または Claude Code を選択します。インストール済みの CLI を使い、現在のユーザーにローカル MCP サーバを登録します。推奨モデルを 2 つダウンロードしてください。`⌘,` でいつでも設定を開けます。
3. ツールが表示されない場合はエージェントを再起動してください。モデルの準備ができたら、次のように依頼します。

> ZQStudio でヘッドホンの広告用に 4 行の英語ナレーションを書いてください。language=english を指定し、温かい女声、澄んだ自然な女声、低く響く男声で同じ一文を試してください。試聴画面を開き、私が選ぶまで待ってください。選んだ声を保存し、最初の行の後に 400 ミリ秒の間を入れて全体を生成してください。

再生ボタンで試聴し、カードをクリックして声を選択・保存します。文字を選んでコメントを追加したり、青いマーカーをクリックして間の長さを変えたりできます。文章の後に `[pause=400]` を入れると 400 ミリ秒の無音が入ります。一行だけ再生成してテイクを比較し、モノラル 24 kHz の PCM WAV を書き出せます。承認すると現在のテイクに確認済みの記録が残ります。公開や編集ソフトへの読み込みは別の操作です。

「設定済み」はクライアントへの登録を確認した状態です。コメントはローカルに保存され、エージェントが `get_review` または `wait_for_review` を使ったときに取得できます。待機が終わっていたら、元の会話でコメントの確認を依頼してください。

## ローカルモデル

| ID | Qwen3-TTS | 容量 |
| --- | --- | --- |
| `voice-design` | VoiceDesign 1.7B BF16 · 説明から声を作成 | 4.52 GB |
| `base` | Base 1.7B BF16 · 保存した声で新しい原稿を読む | 4.54 GB |
| `base-light` | Base 0.6B 8-bit · 保存した声を使う軽量版 | 1.99 GB |

最初の 2 つを推奨します。共通ファイルをハードリンクで共有できる場合は合計約 **8.38 GB** です。モデルは Hugging Face の指定リビジョンから別途ダウンロードし、SHA-256 と読み込みを検証してから有効にします。一時停止すると途中のデータを保持し、キャンセルすると破棄します。モデルを削除しても声と録音は残ります。

データは `~/Library/Application Support/ZQStudio/` に保存されます。SQLite データベースと `Audio/` を一緒にバックアップしてください。`ZQSTUDIO_HOME` に絶対パスを指定すると保存先を分離できます。接続したエージェントは MCP で原稿、コメント、ファイルパスを取得でき、設定によってはクラウドサービスを利用します。

## ほかの MCP クライアント

ローカルの stdio 接続を使用します。アプリを移動した場合はパスを変更してください。ウインドウを閉じたりクライアントを切断したりしても、開始済みの処理は続行できます。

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

## ビルドと検証

Xcode 本体、Swift 6.3、Metal ツールチェーンが必要です。Metal コンパイラがない場合は `xcodebuild -downloadComponent MetalToolchain` を実行します。開発ビルドにはアドホック署名が使われます。

```sh
git clone https://github.com/yuhang-dong/zq-studio.git
cd zq-studio
bash Scripts/build-app.sh
open dist/ZQStudio.app
```

最初の 2 つの検証にはモデルが不要です。最後の検証には推奨モデル 2 つ、APFS ボリュームと Metal デバイスが必要です。モデルを一時的に複製し、独立したライブラリを使います。

```sh
swift test -c release --disable-automatic-resolution -j 6
python3 Scripts/verify-mcp.py
python3 Scripts/verify-mcp.py --live
```

両方の CLI がある場合、Swift テストの先頭に `ZQSTUDIO_TEST_AGENTS=1` を付けると一時ディレクトリで実際の登録処理を検証できます。別のモデル保存先は `--models /absolute/path/to/Models` で指定します。

[実機検証（中国語）](Docs/Validation.md) · [配布手順](Docs/Distribution.md) · [依存関係とクレジット](Docs/Attribution.md)
