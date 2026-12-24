import Foundation
import Testing
@testable import ZQCore

struct ModelCatalogTests {
    @Test("设计模型与复用模型的下载清单均包含文本词表、语音编解码器和固定版本的权重", arguments: ModelID.allCases)
    func pairedTokenizers(model: ModelID) throws {
        let spec = model.spec
        let paths = Set(spec.files.map(\.path))
        #expect(paths.isSuperset(of: ["config.json", "model.safetensors", "vocab.json", "merges.txt",
                                      "speech_tokenizer/config.json", "speech_tokenizer/model.safetensors"]))
        #expect(spec.revision.count == 40)
        #expect(spec.files.allSatisfy { $0.sha256.count == 64 && $0.bytes > 0 })
        #expect(paths.count == spec.files.count)
    }
}
