import Foundation

package typealias EngineFactory = @Sendable (URL) async throws -> any SpeechEngine
typealias JobProgress = @Sendable (Double, StudioMessage) throws -> Void

/// A renderer has exactly one owner (one worker task) and loads a model only
/// if at least one new phrase needs to be spoken.
final class Renderer {
    let model: ModelID
    let batch: AudioBatch
    let load: EngineFactory
    let progress: JobProgress
    private var engine: (any SpeechEngine)?

    init(model: ModelID, batch: AudioBatch, load: @escaping EngineFactory, progress: @escaping JobProgress) {
        self.model = model
        self.batch = batch
        self.load = load
        self.progress = progress
    }

    private func speak(_ text: String, language: SpeechLanguage, description: String? = nil,
                       voice: Voice? = nil) async throws -> Clip {
        try Task.checkCancellation()
        if engine == nil {
            engine = try await load(batch.paths.installed(model))
        }
        guard let engine else { throw StudioError("model_load", StudioMessage(.loadFailed), retryable: true) }
        let url = voice.map { batch.paths.file($0.sample) }
        if let voice, !batch.paths.isComplete(voice.sample) {
            throw StudioError("reference_missing", StudioMessage(.sampleMissing), suggestion: StudioMessage(.chooseAgain))
        }
        let request = SpeechRequest(text: text.trimmed, language: language.rawValue,
                                    instruction: description, reference: url, transcript: voice?.transcript)
        let result = try await engine.generate(request)
        try Task.checkCancellation()
        return try batch.record(result)
    }

    func design(_ ideas: [VoiceIdea], sample: String, language: SpeechLanguage) async throws -> [Voice] {
        var voices = [Voice]()
        for (index, idea) in ideas.enumerated() {
            try progress(Double(index) / Double(ideas.count), StudioMessage(.designing, index + 1, ideas.count))
            let audio = try await speak(sample, language: language, description: idea.description)
            voices.append(Voice(id: UUID(), name: idea.name, description: idea.description, tags: idea.tags,
                                color: index, sample: audio, transcript: sample, language: language))
        }
        return voices
    }

    func preview(_ voice: Voice, text: String, language: SpeechLanguage) async throws -> Clip {
        try progress(0.05, StudioMessage(.previewing))
        return try await speak(text, language: language, voice: voice)
    }

    func render(_ review: Review, voice: Voice, regenerate: UUID?, forceAll: Bool) async throws -> Take {
        var prior = [UUID: Reading]()
        if !forceAll, let latest = review.latest, latest.model == model, latest.voiceId == voice.id {
            for reading in latest.readings where regenerate != reading.line.id {
                prior[reading.line.id] = reading
            }
        }
        var readings = [Reading]()
        let count = review.script.reduce(0) { $0 + $1.parts.count }
        var done = 0
        for (index, line) in review.script.enumerated() {
            try Task.checkCancellation()
            let previous = prior[line.id]
            if let previous, previous.line == line, batch.paths.isComplete(previous.audio) {
                readings.append(previous)
                done += line.parts.count
                continue
            }
            // Match phrases in order. A pause-only edit must never change
            // the delivery or splice a different occurrence of repeated words.
            var phrases = [Clip]()
            var unused = Array(zip(previous?.line.parts ?? [], previous?.phrases ?? []))
            for part in line.parts {
                try progress(Double(done) / Double(count), StudioMessage(.rendering, index + 1, review.script.count))
                if let match = unused.firstIndex(where: { $0.0.text == part.text && batch.paths.isComplete($0.1) }) {
                    phrases.append(unused.remove(at: match).1)
                } else {
                    phrases.append(try await speak(part.text, language: review.language, voice: voice))
                }
                done += 1
            }
            let lineAudio = try batch.assemble(Array(zip(phrases, line.parts.map(\.pauseMs))))
            readings.append(Reading(line: line, phrases: phrases, audio: lineAudio))
        }
        try progress(0.98, StudioMessage(.mixing))
        let audio = try batch.assemble(readings.map { ($0.audio, 0) })
        return Take(id: UUID(), number: review.version + 1, voiceId: voice.id, model: model,
                    readings: readings, audio: audio, created: Date())
    }

}
