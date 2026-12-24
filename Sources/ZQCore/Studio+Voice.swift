import Foundation

extension Studio {
    package func voices() throws -> [Voice] {
        try db.read { try $0.library() }
    }

    package func voice(_ id: UUID) throws -> Voice {
        try db.read { try $0.get(Voice.self, id) }
    }

    @discardableResult
    package func editVoice(_ id: UUID, name: String? = nil, favorite: Bool? = nil,
                           saved: Bool? = nil) throws -> Voice {
        try db.write { tx in
            var voice = try tx.get(Voice.self, id)
            if let name { voice.name = try name.checked(.voiceName, limit: 28) }
            if let saved { voice.saved = saved }
            if let favorite {
                voice.favorite = favorite
                if favorite && saved != false { voice.saved = true }
            }
            if !voice.saved { voice.favorite = false }
            voice.updated = Date()
            try tx.set(voice)
            return voice
        }
    }

    package func design(ideas: [VoiceIdea], sample: String, script: String?,
                        language: SpeechLanguage = .chinese, requestId: String? = nil) throws -> Job {
        guard (1...6).contains(ideas.count) else { throw StudioError("invalid_count", StudioMessage(.voiceLimit)) }
        let ideas = try ideas.map { try $0.validated() }
        let sample = try sample.checked(.sampleText, limit: 100)
        guard !sample.lowercased().contains("[pause"), sample.rangeOfCharacter(from: .alphanumerics) != nil else {
            throw StudioError("invalid_sample", StudioMessage(.noSamplePauses))
        }
        let lines = try Script.parse(script ?? sample)
        let args = ["design", sample, script ?? sample, language.rawValue] +
            ideas.flatMap { [$0.name, $0.description, $0.tags] }
        return try enqueue(requestId, fingerprint: args) { tx, id in
            try requireInstalled(.design)
            let review = Review(id: UUID(), script: lines, voiceIds: [], language: language)
            try tx.set(review)
            return (Job(id: id, kind: .design, model: .design, reviewId: review.id),
                    .design(ideas: ideas, text: sample, language: language))
        }
    }

    package func preview(_ voiceId: UUID, text: String, language: SpeechLanguage? = nil,
                         model: ModelID? = nil, requestId: String? = nil) throws -> Job {
        let clean = try text.checked(.sampleText, limit: 160)
        guard !clean.lowercased().contains("[pause"), clean.rangeOfCharacter(from: .alphanumerics) != nil else {
            throw StudioError("invalid_sample", StudioMessage(.previewLine))
        }
        return try enqueue(requestId, fingerprint: ["preview", voiceId.uuidString, clean,
                                                     language?.rawValue ?? "", model?.rawValue ?? ""]) { tx, id in
            let voice = try tx.get(Voice.self, voiceId)
            let model = try baseModel(model)
            return (Job(id: id, kind: .preview, model: model, reviewId: nil, voiceId: voiceId),
                    .preview(text: clean, language: language ?? voice.language))
        }
    }
}
