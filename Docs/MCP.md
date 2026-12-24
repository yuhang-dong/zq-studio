# ZQStudio MCP 调用指南

服务名为 `zqstudio`，直接以 stdio 启动。每个客户端都可以启动自己的服务进程。只要它们使用同一数据目录，就能读写同一份音色和配音。关闭图形窗口或断开 stdio 后，已提交的后台任务可以继续。没有对外监听的网络端口。

## 注册

优先使用应用的「Agent 接入」。如果需要手动注册，可在代码目录执行对应的官方 CLI 命令。下列命令会更改当前用户配置，只需运行要接入的那一条。

```sh
codex mcp add zqstudio -- "$PWD/dist/ZQStudio.app/Contents/MacOS/zqstudio-mcp"
claude mcp add --scope user --transport stdio zqstudio -- "$PWD/dist/ZQStudio.app/Contents/MacOS/zqstudio-mcp"
```

若应用在「应用程序」中，其他支持本地 stdio 的客户端可参考以下 JSON。路径应指向自己的应用包。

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

工具发现兼容使用 `initialize` 的客户端和带版本元数据的 `server/discover`。运行时同时返回 `structuredContent` 和内容相同的 JSON 文本。以下示例是每个工具的 `arguments` 对象，尖括号中的值需从上一步的结果获取。实际调用时，版本与变更号应使用最新的整数值。

## 首次设计音色

1. 调用 `list_models`。若已获准下载，分别用 `download_model` 安装缺少的 `voice-design` 和 `base`。每个下载都会返回 `jobId`。也可以用已安装的 `base-light` 复用音色。
2. Agent 写好描述、试音句和正式文案后，调用 `design_voices`。同一批次会用相同的试音句，方便人比较。

```json
{
  "ideas": [
    {"name": "清岚", "description": "清澈自然的年轻女声，普通话，语速中等，像和朋友分享。", "tags": "清透 · 自然"},
    {"name": "松间", "description": "沉稳有磁性的男声，中低音，从容清晰，纪录片旁白。", "tags": "沉稳 · 磁性"}
  ],
  "sample": "戴上耳机，让城市的声音慢慢退到远处。",
  "script": "戴上耳机，[pause=400]让城市安静下来。\n现在，只听你喜欢的声音。",
  "language": "chinese",
  "requestId": "earphones-voices-001"
}
```

3. 使用 `get_job` 查询，直到 `active` 为 `false`。等待到时只会结束本次查询。真正可取用的成功状态是 `completed`。

```json
{"jobId": "<jobId>", "waitSeconds": 15}
```

4. 用 `get_review` 读取 `reviewId` 对应的候选音色及本机样音。需要人审听时显式调用 `open_review`，参数相同。无窗口环境可以直接读取 `voices[].sample.path`。

```json
{"reviewId": "<reviewId>"}
```

5. 如果人会在窗口中选择，使用 `wait_for_review` 等待变更。下例假设最后一次读取的 `change` 为 2。变更也可能来自批注或改稿，请检查 `review.selectedVoiceId`。未发生变化时会返回 `changed=false`，稍后仍能用 `get_review` 取回结果。

```json
{"reviewId": "<reviewId>", "sinceChange": 2, "waitSeconds": 20}
```

6. 已从用户处得到明确选择时，也可以用 `select_voice` 提交选择。

```json
{"reviewId": "<reviewId>", "voiceId": "<voices[n].voiceId>", "change": 2}
```

7. 若要长期复用，再用 `update_voice` 保存。选择和保存互相独立。

```json
{"voiceId": "<selectedVoiceId>", "saved": true, "favorite": true}
```

8. 调用 `render_review` 使用当前选中的声音朗读这条配音，再用 `get_job` 取回结果。

```json
{"reviewId": "<reviewId>", "change": 3, "requestId": "earphones-take-001"}
```

完成时可从 `audio.path` 直接取得 24 kHz、单声道、16 位 PCM WAV。路径对应这一版录音，之后改稿不会覆盖。只有在用户明确确认当前版本后，才将其当作已审定的成品交给 Editroom。Agent 在 Editroom 中自己管理项目、素材和时间线。

## 直接复用音色

通过 `list_voices` 搜索已存音色，调用 `synthesize` 创建一条新的独立配音。若只想试读一句，调用 `preview_voice`，无需创建配音。

```json
{
  "voiceId": "<voiceId>",
  "script": "轻轻一按，[pause=300]给自己留一段安静的时间。",
  "model": "base",
  "requestId": "earphones-short-001"
}
```

`language` 可选 `chinese` 和 `english`。设计时默认中文，复用时默认参考录音的语言。切换应用界面语言不会修改脚本或配音语种。旧版保存的录音、音色及原语言信息仍可读取。

## 根据批注改稿

`reviewId` 标识一条配音。`version` 从 0 开始，每发布一版音频加一。`change` 是乐观并发控制用的变更号，修改文案、选择音色、添加或处理批注、生成新版和确认时都会改变。写入前应读取最新值。遇到 `stale_review` 时先重新读取，保留人的新改动。

`comments` 记录原始版本、行号、选中文字、从 0 开始的字符位置、批注和处理状态。偏移以去掉停顿标记后的 Swift Character 计数。`onDraft=true` 表示针对待合成草稿，按 `sourceMarkup` 和 `sourceChange` 定位。历史反馈不会自动成为新版的批注。只保存批注不会让 Agent 发起下一轮对话。

`update_script` 一次提交完整的有序行列表，保留原有行的 `lineId`，新增行省略编号，移除行则不再传入。每项 `markup` 只能包含一行。更新后用返回的最新 `change` 调用 `render_review`。

```json
{
  "reviewId": "<reviewId>",
  "change": 5,
  "lines": [
    {"lineId": "<script[0].lineId>", "markup": "戴上耳机，[pause=600]让城市安静下来。"},
    {"lineId": "<script[1].lineId>", "markup": "现在，只听你喜欢的声音。"}
  ]
}
```

- 每行最多 10 段，每段最多 160 字符，整条最多 80 行和 6,000 字符。停顿为 `[pause=毫秒数]`，范围 100–5000 毫秒，写在有声文字后。换行划分独立录音，不会额外添加固定静音。
- 只改已有停顿的长度时，沿用语段录音并重拼 WAV。修改文字后，同一行内可匹配的未改语段也可复用。修改模型或音色会重录。
- `regenerateLineId` 强制重读指定行，同时处理其他待更新行。`forceAll=true` 要求全部重读。Base 复用的是参考录音和对应文字，不能保证仅凭批注精确控制语气。
- `get_review` 默认给出当前文案和最近一次合成的逐行录音，指定 `version` 可以拿到旧版 `readings`。当 `stale=true` 时，上次录音与当前草稿不匹配。请勿用旧录音代替本次成品。
- `confirmed` 只对当前完整版本有效。使用 `versions[].confirmedAt` 查询历史确认，读取文件前检查 `audio.available`。

## 工具索引

| 调用 | 用途 |
| --- | --- |
| `list_models`、`download_model`、`remove_model` | 模型清单、可释放空间、下载和删除。删除必须有用户授权及 `confirm=true` |
| `list_jobs`、`get_job`、`control_job` | 查询历史与待处理任务，取消、暂停或继续 |
| `design_voices`、`preview_voice`、`synthesize` | 设计 1–6 个音色、试听新文本、创建新配音 |
| `list_voices`、`get_voice`、`update_voice` | 搜索、读取、保存、重命名、收藏和移出音色库 |
| `list_reviews`、`get_review`、`open_review`、`wait_for_review` | 获取配音列表、版本和反馈，显式打开窗口或限时等候 |
| `select_voice`、`update_script`、`render_review` | 改选音色、改稿、生成新版本 |
| `add_comment`、`resolve_comment`、`confirm_review` | 保存反馈、标记处理情况、记录明确确认。代为确认必须有用户授权及 `approved=true` |

## 失败与重试

- 长任务支持 `requestId`。传输中断后用相同参数和相同编号重试，会返回原任务。同一编号换参数会得到 `request_conflict`。已终止的任务需要重新执行时使用新编号。
- `get_job`、`wait_for_review` 的 `waitSeconds` 上限为 25 秒。取消一个等待请求不会取消实际任务。只有 `control_job` 才会要求后台任务停止。
- `cancel` 可取消活动任务。只有模型下载可以 `pause` 和 `resume`。等待状态稳定到 `paused` 或 `cancelled` 后再决定下一步。重复下载进行中的同一个模型会返回已有任务。
- 调用本身失败时 `isError=true`。查询成功但后台工作失败时，请检查 `state=failed` 和 `error`。错误包含 `code`、`message`、`retryable` 及必要时的 `suggestion`。
- `model_missing` 表示需要安装或修复。`model_busy` 表示仍在使用，等待或取消相关任务后再删除。`review_busy` 表示本条配音正在生成，此时仍允许添加批注。
- 后台进程持有任务锁。异常退出后，再次读取任务会识别中断。故障不会把未发布的临时录音当成正式配音。
