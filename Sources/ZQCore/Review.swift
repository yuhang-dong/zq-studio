import Foundation

package enum SpeechLanguage: String, Codable, Sendable {
    case chinese, english

    // Older local stores can contain these raw values. Keep them decodable
    // so voice references, past takes and unfinished work remain accessible.
    case auto, japanese, korean, french, german, italian, portuguese, russian, spanish

    package static let supported: [Self] = [.chinese, .english]
}

package struct VoiceIdea: Codable, Sendable {
    package let name: String
    package let description: String
    package let tags: String

    package init(name: String, description: String, tags: String = "") {
        self.name = name
        self.description = description
        self.tags = tags
    }

    func validated() throws -> Self {
        try VoiceIdea(name: name.checked(.voiceName, limit: 28),
                      description: description.checked(.voiceDescription, limit: 500),
                      tags: tags.isEmpty ? "" : tags.checked(.voiceTag, limit: 36))
    }
}

package struct Voice: Record, Identifiable, Hashable {
    static let table = "voices"
    package let id: UUID
    package var name: String
    package let description: String
    package let tags: String
    package let color: Int
    package let sample: Clip
    package let transcript: String
    package let language: SpeechLanguage
    package var saved = false
    package var favorite = false
    package var updated = Date()
}

package struct Reading: Hashable, Codable, Sendable {
    package let line: ScriptLine
    package let phrases: [Clip]
    package let audio: Clip
}

package struct Take: Identifiable, Hashable, Codable, Sendable {
    package let id: UUID
    package let number: Int
    package let voiceId: UUID
    package let model: ModelID
    package let readings: [Reading]
    package let audio: Clip
    package let created: Date
    package var confirmedAt: Date?
}

package struct Annotation: Identifiable, Hashable, Codable, Sendable {
    package let id: UUID
    package let version: Int
    package let lineId: UUID
    package var source: ScriptLine?
    package var sourceChange: Int?
    package var onDraft: Bool?
    package let quote: String
    package let offset: Int
    package let body: String
    package let date: Date
    package var resolved: Bool
}

package struct Review: Record, Identifiable {
    static let table = "reviews"
    package let id: UUID
    package var script: [ScriptLine]
    package var voiceIds: [UUID]
    package var selectedVoiceId: UUID?
    package let language: SpeechLanguage
    package var takes: [Take] = []
    package var comments: [Annotation] = []
    package var change = 1
    package var updated = Date()
    package var latest: Take? { takes.last }
    package var version: Int { latest?.number ?? 0 }
    package var stale: Bool { latest?.voiceId != selectedVoiceId || latest?.readings.map(\.line) != script }
    package var confirmed: Bool { !stale && latest?.confirmedAt != nil }

    package func currentReading(_ line: ScriptLine) -> Reading? {
        guard let latest, latest.voiceId == selectedVoiceId else { return nil }
        return latest.readings.first { $0.line == line }
    }

    mutating func touch() { change += 1; updated = Date() }

    func check(_ expected: Int?) throws {
        guard expected == nil || expected == change else {
            throw StudioError("stale_review", StudioMessage(.staleReview), retryable: true,
                              suggestion: StudioMessage(.getChange))
        }
    }

    mutating func annotate(lineId: UUID, quote: String?, offset: Int?, body: String) throws {
        guard let line = script.first(where: { $0.id == lineId }) else {
            throw StudioError("line_missing", StudioMessage(.missingLine))
        }
        let excerpt = quote ?? line.text
        let start: Int
        if let offset { start = offset }
        else if let range = line.text.range(of: excerpt) {
            start = line.text.distance(from: line.text.startIndex, to: range.lowerBound)
        } else { start = -1 }
        guard start >= 0, start < line.text.count, !excerpt.trimmed.isEmpty,
              line.text.dropFirst(start).hasPrefix(excerpt) else {
            throw StudioError("quote_mismatch", StudioMessage(.staleSelection), retryable: true)
        }
        comments.append(Annotation(id: UUID(), version: version, lineId: lineId,
                                   source: line, sourceChange: change, onDraft: stale, quote: excerpt,
                                   offset: start, body: try body.checked(.comments, limit: 1000, allowLines: true),
                                   date: Date(), resolved: false))
    }
}
