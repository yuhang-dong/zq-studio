import Foundation
import Testing
@testable import ZQCore

/// These tests isolate the SQLite/worker and audio-editing contracts. The
/// real model tests are separate and use the packaged stdio executable.
final class Scenario: Sendable {
    let folder: URL
    let paths: StudioPaths
    let studio: Studio
    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        paths = try StudioPaths(root: folder)
        studio = try Studio(paths: paths, launcher: .init(launch: { _, _ in }))
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    func designJob() throws -> Job {
        let review = Review(id: UUID(), script: try Script.parse("第一句。\n第二句。"), voiceIds: [], language: .chinese)
        let job = Job(id: UUID(), kind: .design, model: .design, reviewId: review.id)
        let request = Request.design(ideas: [.init(name: "旁白", description: "沉稳的中文旁白")],
                                     text: "这是一段参考录音。", language: .chinese)
        try studio.db.write { tx in
            try tx.set(review)
            try tx.set(job)
            try tx.set(Work(id: job.id, instruction: request))
        }
        return job
    }

    func sampleVoice() throws -> Voice {
        let batch = AudioBatch(paths: paths, job: UUID())
        try batch.begin()
        let audio = try batch.record(tone())
        try batch.publish()
        let voice = Voice(id: UUID(), name: "参考", description: "参考音色", tags: "", color: 0, sample: audio,
                          transcript: "示例。", language: .chinese, saved: true)
        try studio.db.write { try $0.set(voice) }
        return voice
    }
}

func tone(_ cycles: Int = 42) -> [Float] {
    // Exactly 100 ms, nonzero both near the start and near the end.
    (0..<2400).map { 0.25 * sin(Float($0 * cycles) * 2 * Float.pi / 2400) }
}

final class TestEngine: SpeechEngine, Sendable {
    let callback: @Sendable (SpeechRequest) async throws -> [Float]
    init(_ callback: @Sendable @escaping (SpeechRequest) async throws -> [Float]) { self.callback = callback }
    func generate(_ request: SpeechRequest) async throws -> [Float] { try await callback(request) }
}

func expectFailure(_ code: String, _ operation: () throws -> Void) {
    do {
        try operation()
        Issue.record("Expected \(code), but the operation succeeded")
    } catch let error as StudioError { #expect(error.code == code) }
    catch { Issue.record("Expected \(code), got \(error)") }
}
