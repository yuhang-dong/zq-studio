import Foundation
import MCP
import ZQCore

extension AudioTools {
    func addVoiceTools(to server: Server) async {
        let idea: [String: Field] = [
            "name": .string("Short display name.", 28),
            "description": .string("Describe tone, timbre, pacing and delivery for Qwen VoiceDesign.", 500),
            "tags": .string("Optional human-readable traits.", 36)
        ]
        await add(server, "design_voices",
                  "Start a headless Qwen VoiceDesign job. Each idea speaks the same sample. Poll get_job, then get_review to obtain voice IDs and paths. Use open_review only when human review is requested.",
                  ["ideas": .items(idea, required: ["name", "description"], count: 1...6, description: "One to six original voices."),
                   "sample": .string("A continuous line without pause tags. Aim for a natural 3–10 second sentence for later reuse.", 100),
                   "script": .script, "language": .language, "requestId": .request],
                  required: ["ideas", "sample"]) { input in
            let ideas = try input.array("ideas").map { item in
                try VoiceIdea(name: item.string("name"), description: item.string("description"),
                              tags: item.raw["tags"]?.stringValue ?? "")
            }
            return try results.job(studio.design(ideas: ideas, sample: input.string("sample"),
                                                script: input.raw["script"]?.stringValue,
                                                language: input.language ?? .chinese, requestId: input.requestId))
        }

        await add(server, "list_voices",
                  "List locally saved voices with reference WAV paths. Optionally search name, description and tags. Unsaved candidates remain accessible via get_review.",
                  ["query": .string("Text to search for.", 100), "favoritesOnly": .boolean("Return only starred voices.")],
                  read: true) { input in
            let query = input.raw["query"]?.stringValue
            let favoritesOnly = input.raw["favoritesOnly"]?.boolValue == true
            let voices = try studio.voices().filter { voice in
                (!favoritesOnly || voice.favorite) && (query.map {
                    [voice.name, voice.description, voice.tags].joined(separator: " ").localizedCaseInsensitiveContains($0)
                } ?? true)
            }
            return ["voices": .array(voices.map(results.voice))]
        }
        await add(server, "get_voice", "Inspect one voice by ID, including an unsaved candidate and its reference recording.",
                  ["voiceId": .voiceId], required: ["voiceId"], read: true) { input in
            try results.voice(studio.voice(input.id("voiceId")))
        }
        await add(server, "update_voice",
                  "Save a candidate to the library, rename it, toggle favorite, or remove from library (saved=false). Removing clears its star and preserves recordings and reviews.",
                  ["voiceId": .voiceId, "name": .string("New name.", 28),
                   "favorite": .boolean("Favorite also saves the voice."), "saved": .boolean("Include in voice library.")],
                  required: ["voiceId"]) { input in
            let name = input.raw["name"]?.stringValue
            let saved = input.raw["saved"]?.boolValue
            let favorite = input.raw["favorite"]?.boolValue
            guard name != nil || saved != nil || favorite != nil, !(saved == false && favorite == true) else {
                throw Field.invalid("name / saved / favorite")
            }
            return try results.voice(studio.editVoice(input.id("voiceId"), name: name, favorite: favorite, saved: saved))
        }
        await add(server, "preview_voice",
                  "Speak a short test sentence with Base without changing any review or selected voice. Poll get_job for audio.path.",
                  ["voiceId": .voiceId, "text": .string("One sentence, no pause markers.", 160),
                   "language": .language, "model": .base, "requestId": .request],
                  required: ["voiceId", "text"]) { input in
            try results.job(studio.preview(input.id("voiceId"), text: input.string("text"), language: input.language,
                                           model: input.model, requestId: input.requestId))
        }
        await add(server, "synthesize",
                  "Create a new narration with an existing voice and a script you supply. Starts a Base job. Poll get_job for local audio.path, version and reviewId. To change an existing narration use update_script and render_review.",
                  ["voiceId": .voiceId, "script": .script, "language": .language, "model": .base, "requestId": .request],
                  required: ["voiceId", "script"]) { input in
            try results.job(studio.synthesize(voiceId: input.id("voiceId"), script: input.string("script"),
                                              language: input.language, model: input.model, requestId: input.requestId))
        }
    }
}
