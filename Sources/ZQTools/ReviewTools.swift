import AppKit
import Foundation
import MCP
import ZQCore

extension AudioTools {
    func addReviewTools(to server: Server) async {
        await add(server, "list_reviews", "Find recent local narrations, most recently changed first. Default limit 10.",
                  ["limit": .limit], read: true) { input in
            let items = try studio.recentReviews(limit: input.raw["limit"]?.intValue ?? 10)
            return ["reviews": .array(items.map { .object(results.summary($0)) })]
        }
        await add(server, "get_review",
                  "Read the current script, candidate voices, saved comments, active jobs, audio versions and change counter. Optional version selects line-level recordings for comparison. A stale or unconfirmed take is not human approval.",
                  ["reviewId": .reviewId, "version": .integer(1...Int(Int32.max), "Version of readings, defaults to latest.")],
                  required: ["reviewId"], read: true) { input in
            try results.review(studio.review(input.id("reviewId")), version: input.raw["version"]?.intValue)
        }
        await add(server, "wait_for_review",
                  "Wait up to 25 seconds for the review change counter to differ. Returns changed and the current review even on timeout. No messages are pushed after the call ends.",
                  ["reviewId": .reviewId, "sinceChange": .change, "waitSeconds": .wait],
                  required: ["reviewId", "sinceChange"], read: true) { input in
            let id = try input.id("reviewId")
            let change = try input.int("sinceChange")
            let until = ContinuousClock.now + .seconds(input.raw["waitSeconds"]?.intValue ?? 25)
            var revision = try studio.revision()
            var review = try studio.review(id)
            while review.change == change && ContinuousClock.now < until {
                try await Task.sleep(for: .milliseconds(300))
                let current = try studio.revision()
                if revision != current {
                    revision = current
                    review = try studio.review(id)
                }
            }
            review = try studio.review(id)
            return ["changed": .bool(review.change != change), "review": try results.review(review)]
        }
        await add(server, "open_review",
                  "Open this narration in the bundled Mac app for a human to listen and comment. Only call when an interactive review is requested. This does not wait for or imply approval.",
                  ["reviewId": .reviewId], required: ["reviewId"]) { input in
            let review = try studio.review(input.id("reviewId"))
            try await Self.openReview(review.id, paths: studio.paths)
            return ["reviewId": .string(review.id.uuidString), "openRequested": true]
        }

        await add(server, "select_voice",
                  "Select a candidate or saved library voice for this narration. Does not start synthesis or change the voice library.",
                  ["reviewId": .reviewId, "voiceId": .voiceId, "change": .change],
                  required: ["reviewId", "voiceId", "change"]) { input in
            let updated = try studio.select(input.id("voiceId"), reviewId: input.id("reviewId"), expected: input.int("change"))
            return .object(results.summary(updated))
        }
        await add(server, "update_script",
                  "Replace the complete ordered script without rendering. Preserve lineId when editing existing lines. Omit it only for new lines. Prior WAVs are retained. Use render_review to update changed speech.",
                  ["reviewId": .reviewId, "change": .change,
                   "lines": .items(["lineId": .lineId, "markup": .script], required: ["markup"], count: 1...80,
                                   description: "Ordered lines, each markup string must contain exactly one line.")],
                  required: ["reviewId", "change", "lines"]) { input in
            let id = try input.id("reviewId")
            let existing = Set(try studio.review(id).script.map(\.id))
            let lines = try input.array("lines").map { item -> ScriptLine in
                let parsed = try Script.parse(item.string("markup"))
                guard parsed.count == 1, let line = parsed.first else { throw Field.invalid("markup") }
                if let key = item.optionalID("lineId") {
                    guard existing.contains(key) else { throw Field.invalid("lineId") }
                    return ScriptLine(id: key, parts: line.parts)
                }
                return line
            }
            return try results.review(studio.editScript(id, lines: lines, expected: input.int("change")))
        }
        await add(server, "render_review",
                  "Start a new audio version using the selected voice. Reuses unchanged phrases with the same model and voice. All dirty lines are rendered. Poll get_job to retrieve the WAV.",
                  ["reviewId": .reviewId, "change": .change, "model": .base, "requestId": .request,
                   "regenerateLineId": .id("Optionally force another reading of this line."),
                   "forceAll": .boolean("Regenerate every line, even unchanged phrases.")],
                  required: ["reviewId", "change"]) { input in
            try results.job(studio.render(input.id("reviewId"), expected: input.int("change"), model: input.model,
                                          regenerate: input.optionalID("regenerateLineId"),
                                          forceAll: input.raw["forceAll"]?.boolValue ?? false, requestId: input.requestId))
        }
        await addFeedbackTools(to: server)
    }

    private func addFeedbackTools(to server: Server) async {
        await add(server, "add_comment",
                  "Save a local annotation for the current script. Optionally specify the exact quote and offset within line.text without pause tags. Does not push a message to a client.",
                  ["reviewId": .reviewId, "change": .change, "lineId": .lineId,
                   "quote": .string("Exact excerpt. Defaults to the full line.", 1600),
                   "offset": .integer(0...1600, "Zero-based Swift Character index. Defaults to the first match."),
                   "body": .string("Feedback for this line.", 1000)],
                  required: ["reviewId", "change", "lineId", "body"]) { input in
            let updated = try studio.annotate(input.id("reviewId"), lineId: input.id("lineId"),
                                              quote: input.raw["quote"]?.stringValue, offset: input.raw["offset"]?.intValue,
                                              body: input.string("body"), expected: input.int("change"))
            return try results.review(updated)
        }
        await add(server, "resolve_comment", "Mark one comment as handled or reopen it. Preserves the original text and version.",
                  ["reviewId": .reviewId, "change": .change, "commentId": .id("Comment ID returned by get_review."),
                   "resolved": .boolean("True to resolve. False to reopen.")],
                  required: ["reviewId", "change", "commentId", "resolved"]) { input in
            let updated = try studio.resolveComment(input.id("reviewId"), commentId: input.id("commentId"),
                                                    resolved: input.flag("resolved"), expected: input.int("change"))
            return .object(results.summary(updated))
        }
        await add(server, "confirm_review",
                  "Record explicit user approval for the latest complete, non-stale version only. Never infer consent from opening or playing audio. No export to a video project is performed.",
                  ["reviewId": .reviewId, "change": .change, "approved": .boolean("True only with explicit user approval.")],
                  required: ["reviewId", "change", "approved"]) { input in
            guard try input.flag("approved") else { throw StudioError("confirmation_required", StudioMessage(.confirmReview)) }
            return try results.review(studio.confirm(input.id("reviewId"), expected: input.int("change")))
        }
    }

    @MainActor private static func openReview(_ id: UUID, paths: StudioPaths) async throws {
        guard let executable = Bundle.main.executableURL?.resolvingSymlinksInPath(),
              let url = URL(string: "zqstudio://review/\(id.uuidString)") else { throw Field.invalid("reviewId") }
        let app = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard app.pathExtension == "app", Bundle(url: app)?.bundleIdentifier == "studio.zq.ZQStudio" else {
            throw StudioError("ui_unavailable", StudioMessage(.outsideBundle),
                              suggestion: StudioMessage(.manualReview))
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.environment = ["ZQSTUDIO_HOME": paths.root.path]
        do { _ = try await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: config) }
        catch {
            throw StudioError("ui_unavailable", StudioMessage(.openReviewFailed), retryable: true,
                              suggestion: StudioMessage(.openSession))
        }
    }
}
