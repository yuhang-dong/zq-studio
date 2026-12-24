import Foundation
import MCP
import ZQCore

/// Return file locations and time measurements, never large PCM buffers or UI
/// waveform samples. All dates crossing this boundary are ISO 8601 strings.
struct Results: Sendable {
    let studio: Studio

    func audio(_ clip: Clip) -> Value {
        let location = studio.paths.file(clip)
        return [
            "id": .string(clip.id.uuidString), "path": .string(location.path),
            "available": .bool(studio.paths.isComplete(clip)),
            "seconds": .double(clip.duration), "sampleRate": .int(Clip.sampleRate),
            "channels": 1, "format": "wav-pcm16"
        ]
    }

    func job(_ job: Job) throws -> Value {
        var data: [String: Value] = [
            "jobId": .string(job.id.uuidString), "kind": .string(job.kind.rawValue),
            "state": .string(job.state.rawValue), "active": .bool(job.state.active),
            "progress": .double(job.progress), "detail": .string(job.detail),
            "model": .string(job.model.rawValue), "created": .string(job.created.ISO8601Format()),
            "updated": .string(job.updated.ISO8601Format())
        ]
        data["voiceId"] = job.voiceId.map { .string($0.uuidString) }
        data["reviewId"] = job.reviewId.map { .string($0.uuidString) }
        data["version"] = job.resultVersion.map(Value.int)
        data["audio"] = job.output.map(audio)
        if let error = job.failure { data["error"] = try Value(encoding: error.wire) }
        return .object(data)
    }

    func voice(_ voice: Voice) -> Value {
        [
            "voiceId": .string(voice.id.uuidString), "name": .string(voice.name),
            "description": .string(voice.description), "tags": .string(voice.tags),
            "language": .string(voice.language.rawValue), "transcript": .string(voice.transcript),
            "sample": audio(voice.sample), "saved": .bool(voice.saved), "favorite": .bool(voice.favorite)
        ]
    }

    func summary(_ review: Review) -> [String: Value] {
        [
            "reviewId": .string(review.id.uuidString), "change": .int(review.change),
            "version": .int(review.version), "language": .string(review.language.rawValue),
            "selectedVoiceId": review.selectedVoiceId.map { .string($0.uuidString) } ?? .null,
            "stale": .bool(review.stale), "confirmed": .bool(review.confirmed),
            "updated": .string(review.updated.ISO8601Format()),
            "firstLine": .string(review.script.first?.text ?? ""),
            "unresolved": .int(review.comments.filter { !$0.resolved }.count)
        ]
    }

    func line(_ item: ScriptLine) -> Value {
        ["lineId": .string(item.id.uuidString), "text": .string(item.text), "markup": .string(item.markup)]
    }

    func review(_ review: Review, version: Int? = nil) throws -> Value {
        var data = summary(review)
        data["script"] = .array(review.script.map(line))
        data["voices"] = .array(try review.voiceIds.map { voice(try studio.voice($0)) })
        data["comments"] = .array(review.comments.map { comment -> Value in
            ["commentId": .string(comment.id.uuidString), "version": .int(comment.version),
             "lineId": .string(comment.lineId.uuidString), "quote": .string(comment.quote),
             "sourceMarkup": comment.source.map { .string($0.markup) } ?? .null,
             "sourceChange": comment.sourceChange.map(Value.int) ?? .null, "onDraft": .bool(comment.onDraft ?? false),
             "offset": .int(comment.offset), "body": .string(comment.body), "resolved": .bool(comment.resolved),
             "created": .string(comment.date.ISO8601Format())]
        })
        data["versions"] = .array(review.takes.map { take -> Value in
            ["version": .int(take.number), "voiceId": .string(take.voiceId.uuidString),
             "created": .string(take.created.ISO8601Format()), "model": .string(take.model.rawValue),
             "confirmedAt": take.confirmedAt.map { .string($0.ISO8601Format()) } ?? .null, "audio": audio(take.audio)]
        })
        let requested = version ?? review.version
        if let take = review.takes.first(where: { $0.number == requested }) {
            data["readingVersion"] = .int(take.number)
            data["readings"] = .array(take.readings.map { reading -> Value in
                ["line": line(reading.line), "audio": audio(reading.audio)]
            })
        } else if version != nil {
            throw StudioError("version_missing", StudioMessage(.noVersion))
        }
        data["jobs"] = .array(try studio.activeJobs().filter { $0.reviewId == review.id }.map(job))
        return .object(data)
    }
}

extension CallTool.Result {
    static func response(_ result: Value, failed: Bool = false) throws -> Self {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        let text = String(decoding: try encoder.encode(result), as: UTF8.self)
        return Self(content: [.text(text)], structuredContent: result, isError: failed)
    }
}
