import Foundation

/// The server accepts model IDs, never arbitrary repositories or paths.
package enum ModelID: String, Codable, CaseIterable, Sendable, Identifiable {
    case design = "voice-design"
    case base
    case light = "base-light"

    package var id: String { rawValue }
    package var title: String { self == .design ? "Qwen3-TTS VoiceDesign" : "Qwen3-TTS Base" }
    package var purpose: String { AppLanguage.english(purposeKey) }
    package var purposeKey: TextKey {
        switch self {
        case .design: .designVoices
        case .base: .savedVoices
        case .light: .lightVoices
        }
    }
    package var precision: String { self == .light ? "0.6B · 8-bit" : "1.7B · BF16" }
    package var spec: ModelSpec {
        switch self {
        case .design:
            ModelSpec(id: self, repository: "mlx-community/Qwen3-TTS-12Hz-1.7B-VoiceDesign-bf16",
                      revision: "7d3824abff87e49756bb0f83fb5411de75d160c4",
                      files: [
                          Asset("speech_tokenizer/configuration.json", 76, "6bc26d64eb5024b4d1dab5a52371958b429256d6c9d59787f1f5294a54e0cebd"),
                          Asset("preprocessor_config.json", 127, "efdde1022ea9d76928bf7a9cd53139138f5ba2e466e837f08f6105ab1af1c119"),
                          Asset("speech_tokenizer/preprocessor_config.json", 234, "fcb3805e597e786d4067706e602f6688524640f8d3396790e2e09b5942fcbdfb"),
                          Asset("generation_config.json", 245, "f1b90b4513f3b34c62851049e2492d7b4c5940daf1276f89c82b8ef04127f3aa"),
                          Asset("speech_tokenizer/config.json", 2336, "ee65bb901c876664ab8707c487157aa1a6ee57c65969b28fb5ec9dc211e68167"),
                          Asset("config.json", 5232, "8a9be83c045ee9ab9d2e6609655f547b9291a070f5acae3428c3ff07a365de40"),
                          Asset("tokenizer_config.json", 7344, "dc3c31c3bdaedd5016382bb3cbe07323026775ad51f5a4fb564505992ae4a670"),
                          Asset("model.safetensors.index.json", 32458, "abf019e063dcc595d7aef7c9554d2806ffdc58746a7ac6238cb26177af8d431f"),
                          Asset("merges.txt", 1671839, "599bab54075088774b1733fde865d5bd747cbcc7a547c5bc12610e874e26f5e3"),
                          Asset("vocab.json", 2776833, "ca10d7e9fb3ed18575dd1e277a2579c16d108e32f27439684afa0e10b1440910"),
                          Asset("speech_tokenizer/model.safetensors", 682293092, "836b7b357f5ea43e889936a3709af68dfe3751881acefe4ecf0dbd30ba571258"),
                          Asset("model.safetensors", 3833402589, "96ae28bec2205ec0b5e0c750bea2b8a5deac4f14d33a8a25a5f753299486b70e")
                      ])
        case .base:
            ModelSpec(id: self, repository: "mlx-community/Qwen3-TTS-12Hz-1.7B-Base-bf16",
                      revision: "a6eb4f68e4b056f1215157bb696209bc82a6db48",
                      files: [
                          Asset("speech_tokenizer/configuration.json", 76, "6bc26d64eb5024b4d1dab5a52371958b429256d6c9d59787f1f5294a54e0cebd"),
                          Asset("preprocessor_config.json", 127, "efdde1022ea9d76928bf7a9cd53139138f5ba2e466e837f08f6105ab1af1c119"),
                          Asset("speech_tokenizer/preprocessor_config.json", 234, "fcb3805e597e786d4067706e602f6688524640f8d3396790e2e09b5942fcbdfb"),
                          Asset("generation_config.json", 245, "f1b90b4513f3b34c62851049e2492d7b4c5940daf1276f89c82b8ef04127f3aa"),
                          Asset("speech_tokenizer/config.json", 2336, "ee65bb901c876664ab8707c487157aa1a6ee57c65969b28fb5ec9dc211e68167"),
                          Asset("config.json", 5317, "39ffdadc03c1a7c7f8116ee8830d6a577ac87039edcbd88759b4fcc4db272070"),
                          Asset("tokenizer_config.json", 7344, "dc3c31c3bdaedd5016382bb3cbe07323026775ad51f5a4fb564505992ae4a670"),
                          Asset("model.safetensors.index.json", 38742, "f5bb337c2f77c5046024c7342ed8d6ade28fdfbab862baf9f13269743b920005"),
                          Asset("merges.txt", 1671839, "599bab54075088774b1733fde865d5bd747cbcc7a547c5bc12610e874e26f5e3"),
                          Asset("vocab.json", 2776833, "ca10d7e9fb3ed18575dd1e277a2579c16d108e32f27439684afa0e10b1440910"),
                          Asset("speech_tokenizer/model.safetensors", 682293092, "836b7b357f5ea43e889936a3709af68dfe3751881acefe4ecf0dbd30ba571258"),
                          Asset("model.safetensors", 3857414009, "81fb76175ff74e69be25fef2cc3e54f016df3034f1514c8e1c89da06a3510cff")
                      ])
        case .light:
            ModelSpec(id: self, repository: "mlx-community/Qwen3-TTS-12Hz-0.6B-Base-8bit",
                      revision: "50f45ef0047cde7e84c2ef04326acb8ada2436a7",
                      files: [
                          Asset("speech_tokenizer/configuration.json", 76, "6bc26d64eb5024b4d1dab5a52371958b429256d6c9d59787f1f5294a54e0cebd"),
                          Asset("preprocessor_config.json", 127, "efdde1022ea9d76928bf7a9cd53139138f5ba2e466e837f08f6105ab1af1c119"),
                          Asset("speech_tokenizer/preprocessor_config.json", 234, "fcb3805e597e786d4067706e602f6688524640f8d3396790e2e09b5942fcbdfb"),
                          Asset("generation_config.json", 245, "f1b90b4513f3b34c62851049e2492d7b4c5940daf1276f89c82b8ef04127f3aa"),
                          Asset("speech_tokenizer/config.json", 2336, "ee65bb901c876664ab8707c487157aa1a6ee57c65969b28fb5ec9dc211e68167"),
                          Asset("config.json", 5522, "b404fb6f99dac6f7a81f3a03af5675b131ecf9936ac75a7c9d75e54044600044"),
                          Asset("tokenizer_config.json", 7344, "dc3c31c3bdaedd5016382bb3cbe07323026775ad51f5a4fb564505992ae4a670"),
                          Asset("model.safetensors.index.json", 77731, "7829f1cc24f5cbd7d7a3ba888bb08c7cf52d82ba79a4f0f3756d41f8bf5e52b4"),
                          Asset("merges.txt", 1671839, "599bab54075088774b1733fde865d5bd747cbcc7a547c5bc12610e874e26f5e3"),
                          Asset("vocab.json", 2776833, "ca10d7e9fb3ed18575dd1e277a2579c16d108e32f27439684afa0e10b1440910"),
                          Asset("speech_tokenizer/model.safetensors", 682293092, "836b7b357f5ea43e889936a3709af68dfe3751881acefe4ecf0dbd30ba571258"),
                          Asset("model.safetensors", 1304461214, "9488e7005cc0cf44f8804eb543668d0763bb1c649ce6f1eddc663519524b3182")
                      ])
        }
    }
}

package struct ModelSpec: Sendable {
    let id: ModelID
    let repository: String
    let revision: String
    let files: [Asset]
    package var bytes: Int64 { files.reduce(0) { $0 + $1.bytes } }
    var remote: URL {
        URL(string: "https://huggingface.co")!.appending(path: repository)
            .appending(path: "resolve").appending(path: revision)
    }
}

struct Asset: Sendable {
    let path: String
    let bytes: Int64
    let sha256: String
    init(_ path: String, _ bytes: Int64, _ sha256: String) {
        self.path = path
        self.bytes = bytes
        self.sha256 = sha256
    }
}
