import Foundation

extension Studio {
    package func review(_ id: UUID) throws -> Review {
        try db.read { try $0.get(Review.self, id) }
    }

    package func recentReviews(limit: Int = 10) throws -> [Review] {
        try db.read { try $0.list(Review.self, limit: limit) }
    }

    package func reviewVoices(_ id: UUID) throws -> [Voice] {
        try db.read { tx in
            try tx.get(Review.self, id).voiceIds.map { try tx.get(Voice.self, $0) }
        }
    }

    /// The revision counter is independent of the audio version; changing a
    /// comment should wake waiting agents but should not invalidate the WAV.
    private func mutate(_ id: UUID, expected: Int?, whileBusy: Bool = false,
                        change: (inout Review, Transaction) throws -> Void) throws -> Review {
        try db.write { tx in
            var review = try tx.get(Review.self, id)
            try review.check(expected)
            if !whileBusy { try requireAvailable(id, in: tx) }
            try change(&review, tx)
            review.touch()
            try tx.set(review)
            return review
        }
    }

    @discardableResult
    package func select(_ voiceId: UUID, reviewId: UUID, expected: Int? = nil) throws -> Review {
        try mutate(reviewId, expected: expected) { review, tx in
            let voice = try tx.get(Voice.self, voiceId)
            if !review.voiceIds.contains(voiceId) {
                guard voice.saved else { throw StudioError("voice_not_saved", StudioMessage(.saveFirst)) }
                review.voiceIds.append(voiceId)
            }
            review.selectedVoiceId = voiceId
        }
    }

    @discardableResult
    package func editScript(_ id: UUID, lines: [ScriptLine], expected: Int) throws -> Review {
        try Script.validate(lines)
        return try mutate(id, expected: expected) { review, _ in review.script = lines }
    }

    @discardableResult
    package func annotate(_ id: UUID, lineId: UUID, quote: String? = nil, offset: Int? = nil,
                          body: String, expected: Int) throws -> Review {
        try mutate(id, expected: expected, whileBusy: true) { review, _ in
            try review.annotate(lineId: lineId, quote: quote, offset: offset, body: body)
        }
    }

    @discardableResult
    package func resolveComment(_ id: UUID, commentId: UUID, resolved: Bool, expected: Int) throws -> Review {
        try mutate(id, expected: expected, whileBusy: true) { review, _ in
            guard let index = review.comments.firstIndex(where: { $0.id == commentId }) else {
                throw StudioError("not_found", StudioMessage(.missingComment))
            }
            review.comments[index].resolved = resolved
        }
    }

    @discardableResult
    package func confirm(_ id: UUID, expected: Int) throws -> Review {
        try mutate(id, expected: expected) { review, _ in
            guard !review.stale, let latest = review.latest else {
                throw StudioError("not_rendered", StudioMessage(.renderFirst))
            }
            try paths.requireComplete(latest.audio)
            review.takes[review.takes.count - 1].confirmedAt = .now
        }
    }

    package func synthesize(voiceId: UUID, script: String, language: SpeechLanguage? = nil,
                            model: ModelID? = nil, requestId: String? = nil) throws -> Job {
        let lines = try Script.parse(script)
        let key = ["synthesize", voiceId.uuidString, script, language?.rawValue ?? "", model?.rawValue ?? ""]
        return try enqueue(requestId, fingerprint: key) { tx, jobId in
            let voice = try tx.get(Voice.self, voiceId)
            let model = try baseModel(model)
            let review = Review(id: UUID(), script: lines, voiceIds: [voiceId], selectedVoiceId: voiceId,
                                language: language ?? voice.language)
            try tx.set(review)
            return (Job(id: jobId, kind: .render, model: model, reviewId: review.id, voiceId: voiceId),
                    .render(regenerate: nil, forceAll: false))
        }
    }

    package func render(_ id: UUID, expected: Int, model: ModelID? = nil, regenerate: UUID? = nil,
                        forceAll: Bool = false, requestId: String? = nil) throws -> Job {
        let key = ["render",id.uuidString,String(expected),model?.rawValue ?? "",
                   regenerate?.uuidString ?? "", String(forceAll)]
        return try enqueue(requestId, fingerprint: key) { tx, jobId in
            let review = try tx.get(Review.self, id)
            try review.check(expected)
            try requireAvailable(id, in: tx)
            guard let voice = review.selectedVoiceId else {
                throw StudioError("voice_required", StudioMessage(.chooseFirst))
            }
            if let regenerate, !review.script.contains(where: { $0.id == regenerate }) {
                throw StudioError("line_missing", StudioMessage(.lineRemoved))
            }
            let model = try baseModel(model)
            return (Job(id: jobId, kind: .render, model: model, reviewId: id, voiceId: voice),
                    .render(regenerate: regenerate, forceAll: forceAll))
        }
    }
}
