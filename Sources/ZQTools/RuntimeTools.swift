import Foundation
import MCP
import ZQCore

extension AudioTools {
    func addRuntimeTools(to server: Server) async {
        await add(server, "list_models",
                  "Inspect pinned local Qwen3-TTS models, remaining download bytes, reclaimable space and active or paused transfers. VoiceDesign creates voices. Base reads new scripts in those voices.",
                  read: true) { _ in
            let downloads = try studio.pendingJobs().filter { $0.kind == .download }
            return ["models": try Value(encoding: studio.modelList()), "downloads": .array(try downloads.map(results.job))]
        }
        await add(server, "download_model",
                  "Download a model from Hugging Face and verify checksums and local loading. Reuses an active download. Resume paused jobs with control_job. Poll get_job until completed.",
                  ["model": .model, "requestId": .request], required: ["model"], network: true) { input in
            guard let model = input.model else { throw Field.invalid("model") }
            return try results.job(studio.install(model, requestId: input.requestId))
        }
        await add(server, "remove_model",
                  "Remove only ZQStudio's local weights and partial downloads. Requires explicit user confirmation. Preserves voices, audio and feedback. Fails while the model is in use.",
                  ["model": .model, "confirm": .boolean("True only after user approval for this specific model.")],
                  required: ["model", "confirm"], destructive: true) { input in
            guard try input.flag("confirm"), let id = input.model else {
                throw StudioError("confirmation_required", StudioMessage(.confirmRemoval))
            }
            try studio.removeModel(id)
            return ["model": .string(id.rawValue), "installed": false]
        }
        await add(server, "get_job",
                  "Get state, progress (0–1), structured failure, reviewId and resulting local WAV path. Optionally wait up to 25 seconds. A design job returns candidates via get_review.",
                  ["jobId": .jobId, "waitSeconds": .wait], required: ["jobId"], read: true) { input in
            let id = try input.id("jobId")
            let until = ContinuousClock.now + .seconds(input.raw["waitSeconds"]?.intValue ?? 0)
            var job = try studio.job(id)
            while job.state.active && ContinuousClock.now < until {
                try await Task.sleep(for: .milliseconds(240))
                job = try studio.job(id)
            }
            return try results.job(job)
        }
        await add(server, "list_jobs", "Inspect recent jobs, newest first. Default limit 20. Set pendingOnly to list all active and paused work.",
                  ["limit": .limit, "pendingOnly": .boolean("Include only active or paused jobs.")], read: true) { input in
            let jobs = try input.raw["pendingOnly"]?.boolValue == true
                ? studio.pendingJobs() : studio.jobs(limit: input.raw["limit"]?.intValue ?? 20)
            return ["jobs": .array(try jobs.map(results.job))]
        }
        await add(server, "control_job",
                  "Cancel active work, pause a download, or resume a paused download. Poll get_job until the requested state becomes final. Cancelling discards unpublished audio.",
                  ["jobId": .jobId, "action": .choice(["cancel", "pause", "resume"], "Pause/resume apply to downloads only.")],
                  required: ["jobId", "action"], network: true) { input in
            guard let action = try JobControl(rawValue: input.string("action")) else { throw Field.invalid("action") }
            return try results.job(studio.control(input.id("jobId"), action))
        }
    }
}
