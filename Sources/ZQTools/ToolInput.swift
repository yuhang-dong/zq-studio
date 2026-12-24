import Foundation
import MCP
import ZQCore

/// These types drive both discovery and runtime validation. Strictly reject
/// unknown arguments and wrong types instead of silently applying defaults.
indirect enum Field: Sendable {
    case string(String, Int)
    case choice([String], String)
    case id(String)
    case integer(ClosedRange<Int>, String)
    case boolean(String)
    case items([String: Field], required: [String], count: ClosedRange<Int>, description: String)

    static let reviewId = id("Review ID returned by design_voices or synthesize.")
    static let voiceId = id("ID of a candidate or library voice.")
    static let jobId = id("Background job ID.")
    static let change = integer(1...Int(Int32.max), "Latest change from get_review, for optimistic concurrency.")
    static let lineId = id("Line ID from the current script.")
    static let language = choice(SpeechLanguage.supported.map(\.rawValue),
                                 "Spoken language, independent of the app interface. Defaults to Chinese for design or the reference language for synthesis.")
    static let model = choice(ModelID.allCases.map(\.rawValue), "Local model ID from list_models.")
    static let base = choice([ModelID.base.rawValue, ModelID.light.rawValue], "Default uses installed 1.7B Base, falling back to 0.6B if needed.")
    static let request = string("Unique idempotency key. Repeating the same arguments returns the original job, even after failure. Use a new key to retry.", 120)
    static let script = string("Narration, one line per sentence. Insert [pause=400] after text for 100–5000 ms of silence. Up to 80 lines, 10 phrases per line, 160 characters per phrase.", 6000)
    static let limit = integer(1...100, "Maximum number of items.")
    static let wait = integer(0...25, "Wait at most this many seconds. Timing out does not cancel the job.")

    var schema: Value {
        switch self {
        case let .string(description, length):
            ["type": "string", "minLength": 1, "maxLength": .int(length), "description": .string(description)]
        case let .choice(values, description):
            ["type": "string", "enum": .array(values.map(Value.string)), "description": .string(description)]
        case let .integer(range, description):
            ["type": "integer", "minimum": .int(range.lowerBound), "maximum": .int(range.upperBound),
             "description": .string(description)]
        case .id(let description):
            ["type": "string", "format": "uuid", "description": .string(description)]
        case .boolean(let description):
            ["type": "boolean", "description": .string(description)]
        case let .items(children, required, count, description):
            ["type": "array", "items": Self.object(children, required),
             "minItems": .int(count.lowerBound), "maxItems": .int(count.upperBound), "description": .string(description)]
        }
    }

    static func object(_ fields: [String: Field], _ required: [String]) -> Value {
        ["type": "object", "properties": .object(fields.mapValues(\.schema)), "additionalProperties": false,
         "required": .array(required.map(Value.string))]
    }

    static func validate(_ raw: [String: Value], _ fields: [String: Field], _ required: [String]) throws {
        for name in required where raw[name] == nil { throw invalid(name) }
        for (name, value) in raw {
            guard let field = fields[name] else { throw invalid(name) }
            switch (field, value) {
            case let (.string(_, max), .string(text)) where !text.trimmed.isEmpty && text.count <= max: break
            case let (.choice(allowed, _), .string(text)) where allowed.contains(text): break
            case let (.id, .string(text)) where UUID(uuidString: text) != nil: break
            case let (.integer(range, _), .int(number)) where range.contains(number): break
            case (.boolean, .bool): break
            case let (.items(children, keys, range, _), .array(items)) where range.contains(items.count):
                for item in items {
                    guard case let .object(object) = item else { throw invalid(name) }
                    try validate(object, children, keys)
                }
            default: throw invalid(name)
            }
        }
    }

    static func invalid(_ name: String) -> StudioError {
        StudioError("invalid_argument", StudioMessage(.invalidParameter, name.prefix(60)),
                    suggestion: StudioMessage(.checkSchema))
    }
}

struct Inputs: Sendable {
    let raw: [String: Value]
    func string(_ field: String) throws -> String {
        guard let result = raw[field]?.stringValue else { throw Field.invalid(field) }
        return result
    }
    func id(_ field: String) throws -> UUID {
        guard let id = optionalID(field) else { throw Field.invalid(field) }
        return id
    }
    func optionalID(_ field: String) -> UUID? { raw[field]?.stringValue.flatMap(UUID.init(uuidString:)) }
    func int(_ field: String) throws -> Int {
        guard let result = raw[field]?.intValue else { throw Field.invalid(field) }
        return result
    }
    func flag(_ field: String) throws -> Bool {
        guard let result = raw[field]?.boolValue else { throw Field.invalid(field) }
        return result
    }
    func array(_ field: String) throws -> [Inputs] {
        guard let values = raw[field]?.arrayValue else { throw Field.invalid(field) }
        return try values.map {
            guard let item = $0.objectValue else { throw Field.invalid(field) }
            return Inputs(raw: item)
        }
    }
    var language: SpeechLanguage? { raw["language"]?.stringValue.flatMap(SpeechLanguage.init(rawValue:)) }
    var model: ModelID? { raw["model"]?.stringValue.flatMap(ModelID.init(rawValue:)) }
    var requestId: String? { raw["requestId"]?.stringValue }
}
