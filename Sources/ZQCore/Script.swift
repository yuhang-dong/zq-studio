import Foundation

package struct Part: Codable, Hashable, Sendable {
    package var text: String
    package var pauseMs: Int

    package init(_ text: String, pauseMs: Int = 0) {
        self.text = text
        self.pauseMs = pauseMs
    }
}

package struct ScriptLine: Codable, Identifiable, Hashable, Sendable {
    package let id: UUID
    package var parts: [Part]

    package init(id: UUID = UUID(), parts: [Part]) {
        self.id = id
        self.parts = parts
    }

    package var text: String { parts.map(\.text).joined() }
    package var markup: String {
        parts.map { $0.text + ($0.pauseMs == 0 ? "" : "[pause=\($0.pauseMs)]") }.joined()
    }
}

extension String {
    package var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    func checked(_ label: TextKey, limit: Int, allowLines: Bool = false) throws -> String {
        let cleaned = trimmed
        guard !cleaned.isEmpty, cleaned.count <= limit, cleaned.utf8.count <= limit * 16,
              !cleaned.contains("\0"), !cleaned.contains("<|"), !cleaned.contains("|>"),
              allowLines || cleaned.rangeOfCharacter(from: .newlines) == nil else {
            throw StudioError("invalid_input", StudioMessage(invalidField: label, limit: limit))
        }
        return cleaned
    }
}

package enum Script {
    /// Pauses are placed between phrases, never sent as literal text to the model.
    package static func parse(_ source: String) throws -> [ScriptLine] {
        let raw = try source.checked(.narrationLine, limit: 6_000, allowLines: true)
        let lines = try raw.split(whereSeparator: \.isNewline).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { line in
                let sections = line.trimmingCharacters(in: .whitespaces).components(separatedBy: "[pause=")
                var parts = [Part]()
                var text = sections[0]
                for section in sections.dropFirst() {
                    guard let end = section.firstIndex(of: "]"),
                          let ms = Int(section[..<end]), (100...5_000).contains(ms), !text.trimmed.isEmpty
                    else { throw StudioError("invalid_pause", StudioMessage(.pauseAfterText)) }
                    parts.append(Part(text, pauseMs: ms))
                    text = String(section[section.index(after: end)...])
                }
                if !text.trimmed.isEmpty { parts.append(Part(text)) }
                return ScriptLine(parts: parts)
            }
        try validate(lines)
        return lines
    }

    package static func validate(_ lines: [ScriptLine]) throws {
        guard (1...80).contains(lines.count), Set(lines.map(\.id)).count == lines.count,
              lines.reduce(0, { $0 + $1.markup.count }) <= 6_000 else {
            throw StudioError("invalid_script", StudioMessage(.scriptLimit))
        }
        for line in lines {
            guard (1...10).contains(line.parts.count) else {
                throw StudioError("invalid_script", StudioMessage(.phraseLimit))
            }
            for (i, part) in line.parts.enumerated() {
                _ = try part.text.checked(.phrase, limit: 160)
                guard !part.text.lowercased().contains("[pause"),
                      (100...5_000).contains(part.pauseMs) || (part.pauseMs == 0 && i == line.parts.count - 1)
                else { throw StudioError("invalid_pause", StudioMessage(.pauseSyntax)) }
                guard part.text.rangeOfCharacter(from: .alphanumerics) != nil else {
                    throw StudioError("invalid_script", StudioMessage(.betweenPauses))
                }
            }
        }
    }
}
