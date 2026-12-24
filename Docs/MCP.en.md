# ZQStudio MCP guide

[简体中文](MCP.md) · [Installation and settings](../README.md)

ZQStudio exposes 22 tools over local stdio. The agent owns the script and the editing workflow. The server manages models, voices, jobs, reviews and files. A separate worker lets accepted jobs continue when the client exits. No TCP listener or window is required.

## Register a client

Use **Settings → Agents** or run the command for your installed client. Each command changes the current user's client configuration. Adjust the path if the app is elsewhere.

```sh
codex mcp add zqstudio -- /Applications/ZQStudio.app/Contents/MacOS/zqstudio-mcp
claude mcp add --scope user --transport stdio zqstudio -- /Applications/ZQStudio.app/Contents/MacOS/zqstudio-mcp
```

The app checks registration. The client decides when to start a server. A comment cannot initiate a new chat.

## Design a voice and render a take

1. Use `tools/list` for input schemas and `list_models` for installed models. With permission to download, call `download_model` for `voice-design` and a Base model. Wait for each job to complete.
2. Call `design_voices` with one to six ideas and one common audition line. A sample must be continuous speech without pause markers. Specify `english` or `chinese` independently of the interface. Design defaults to Chinese.

```json
{
  "ideas": [
    {"name": "June", "description": "Warm, friendly young woman, relaxed delivery, clear American English."},
    {"name": "Forest", "description": "Calm male narrator, low and resonant, measured conversational English."}
  ],
  "sample": "Put on your headphones and let the sounds of the city fade away.",
  "script": "Put on your headphones.[pause=400]\nTake a moment for yourself.",
  "language": "english",
  "requestId": "headphones-voices-001"
}
```

3. Use the returned `jobId` with `get_job`. Wait up to 25 seconds per call. Repeat while `active` is true. Require `state == "completed"` before using the result. A failed job carries a structured error even when the query itself succeeded.
4. Pass the returned `reviewId` to `get_review`. Listen via `voices[].sample.path` or use `open_review` when the user wants the Mac window. Keep the latest `change` value.
5. For human selection, call `wait_for_review` with `reviewId`, `sinceChange` and `waitSeconds`. A change may be a comment or edit. Check `review.selectedVoiceId` before rendering. On timeout the agent may check again later. If the user already specified a voice, use `select_voice` with `reviewId`, `voiceId` and the latest `change`.
6. Save a voice for future work with `update_voice` and `saved: true`. Selection and saving are independent. Call `render_review` with `reviewId`, the current `change` and a fresh `requestId`. The completed job supplies `audio.path` for the 24 kHz mono 16-bit PCM WAV. Check `audio.available` before reading.

## Reuse a voice

Find a saved voice with `list_voices`. Use `preview_voice` for a short audition, or `synthesize` for a new standalone review and WAV. Substitute the real voice ID.

```json
{
  "voiceId": "<voiceId>",
  "language": "english",
  "script": "You have a moment.[pause=500]Make it yours.",
  "model": "base",
  "requestId": "headphones-final-001"
}
```

## Review and revise

- `version` counts published audio takes. `change` is the current revision of the whole review, including edits, comments and approval. On `stale_review`, reload with `get_review` and preserve intervening edits.
- Send the full ordered `lines` array to `update_script`. Preserve each retained `lineId`, omit it for a new line and omit removed lines entirely. Each `markup` value must fit on one line. A review accepts 1–80 lines, up to 10 phrases per line, 160 characters per phrase and 6,000 characters in total.
- Place `[pause=400]` after speech to add 400 ms of silence. Allowed durations are 100–5000 ms. A newline starts a separately editable recording. Changing an existing pause duration can reuse the speech on both sides.
- `add_comment` can anchor a quote to a line. Offsets count Swift characters in the plain text with pause tags removed. Look at `version`, `onDraft`, `sourceMarkup` and `sourceChange` before applying edits. Use `resolve_comment` after addressing a note.
- Use `render_review` after edits. Set `regenerateLineId` to reread a specific line or `forceAll` to reread everything. A stale take is still playable. Use `get_review` with a version number to retrieve earlier readings.
- Call `confirm_review` with `approved: true` only after explicit approval of the current take. The record is version-specific. Pass the selected file to the editing tool in a separate step.

## Job control and failures

| Goal | Tools |
| --- | --- |
| Models and storage | `list_models`, `download_model`, `remove_model` |
| Background work | `list_jobs`, `get_job`, `control_job` |
| Voice generation | `design_voices`, `preview_voice`, `synthesize` |
| Voice library | `list_voices`, `get_voice`, `update_voice` |
| Review and history | `list_reviews`, `get_review`, `open_review`, `wait_for_review` |
| Revision | `select_voice`, `update_script`, `render_review` |
| Feedback | `add_comment`, `resolve_comment`, `confirm_review` |

A transport retry with the same `requestId` and identical arguments returns the original job. A different payload gives `request_conflict`. Use a new ID for a deliberate retry of a failed job.

Only `control_job` cancels work. After requesting cancellation, poll until the state stabilizes. Only model downloads allow `pause` and `resume`. Canceling a wait leaves the job alone. Model removal requires specific approval and `confirm: true`.

Tool failures have `isError: true` and an error with `code`, `message`, `retryable` and an optional `suggestion`. For `model_missing`, install or repair the model. For `model_busy`, wait for completion or cancel the job before deleting the model. During `review_busy`, comments are still allowed.

[Executable stdio and hardware scenarios](../Scripts/verify-mcp.py)
