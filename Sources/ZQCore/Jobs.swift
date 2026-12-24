import Foundation

package enum JobState: String, Codable, Sendable {
    case queued, running, pausing, paused, cancelling, cancelled, completed, failed

    package var active: Bool {
        switch self {
        case .queued, .running, .pausing, .cancelling: true
        default: false
        }
    }
}

package enum JobKind: String, Codable, Sendable {
    case download, design, render, preview
}

package enum JobControl: String, Codable, Sendable {
    case cancel, pause, resume
}

package struct Job: Record, Identifiable {
    static let table = "jobs"
    package let id: UUID
    package let kind: JobKind
    package let model: ModelID
    package let reviewId: UUID?
    package var voiceId: UUID? = nil
    package var state: JobState = .queued
    package var progress = 0.0
    package private(set) var detail = AppLanguage.english(.queued)
    private(set) var detailText: StudioMessage? = StudioMessage(.queued)
    package var output: Clip?
    package var resultVersion: Int?
    package var failure: StudioError?
    package var created = Date.now
    package var updated = Date.now

    mutating func setDetail(_ text: StudioMessage) {
        detailText = text
        detail = text.english
    }

    package func detail(in language: AppLanguage) -> String {
        if let failure { return failure.message(in: language) }
        if let detailText { return detailText.rendered(in: language, fallback: detail) }
        // Jobs created before localization stored only the rendered detail.
        switch state {
        case .completed: return language(.completed)
        case .cancelled: return language(.canceled)
        case .paused: return language(.paused)
        default: return detail
        }
    }

    mutating func finish(_ state: JobState, failure: StudioError? = nil) {
        self.state = state
        self.failure = failure
        self.updated = .now
        switch state {
        case .completed: progress = 1; setDetail(StudioMessage(.completed))
        case .failed:
            setDetail(StudioMessage(.failed))
            if let failure { detail = failure.message }
        case .paused: setDetail(StudioMessage(.paused))
        case .cancelled: setDetail(StudioMessage(.canceled))
        default: break
        }
    }
}

struct Work: Record {
    static let table = "work"
    let id: UUID
    let instruction: Request
}

enum Request: Codable, Sendable {
    case download
    case design(ideas: [VoiceIdea], text: String, language: SpeechLanguage)
    case render(regenerate: UUID?, forceAll: Bool)
    case preview(text: String, language: SpeechLanguage)
}

package struct SpeechRequest: Sendable {
    package let text: String
    package let language: String
    package let instruction: String?
    package let reference: URL?
    package let transcript: String?
}

package protocol SpeechEngine: AnyObject {
    func generate(_ request: SpeechRequest) async throws -> [Float]
}

/// Child processes outlive an MCP stdin closing. Keep their inherited file
/// descriptors off the protocol's pipes. The database carries structured errors.
struct WorkerLauncher: Sendable {
    var launch: @Sendable (StudioPaths, UUID) throws -> Void = { paths, id in
        let process = Process()
        process.executableURL = try StudioPaths.sibling("zqstudio-worker")
        process.arguments = [id.uuidString]
        process.currentDirectoryURL = paths.root
        var environment = ProcessInfo.processInfo.environment
        environment["ZQSTUDIO_HOME"] = paths.root.path
        environment["HF_HUB_OFFLINE"] = "1"
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }
}
