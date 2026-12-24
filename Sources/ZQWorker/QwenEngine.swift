import Foundation
import Metal
import MLX
import MLXAudioCore
import MLXAudioTTS
import ZQCore

/// Kept out of the app and stdio server so model memory, library diagnostics and
/// failures in native kernels never leak across the user/transport boundary.
final class QwenEngine: SpeechEngine {
    private let model: Qwen3TTSModel
    private var reference: (url: URL, samples: MaterializedArray)?

    init(directory: URL) async throws {
        guard let device = MTLCreateSystemDefaultDevice(), let executable = Bundle.main.executableURL else {
            throw StudioError("metal_unavailable", StudioMessage(.metalMissing))
        }
        let bin = executable.resolvingSymlinksInPath().deletingLastPathComponent()
        let library = bin.lastPathComponent == "MacOS"
            ? bin.deletingLastPathComponent().appending(path: "Resources/mlx.metallib")
            : bin.appending(path: "mlx.metallib")
        guard (try? device.makeLibrary(URL: library)) != nil else {
            throw StudioError("metal_library", StudioMessage(.kernelMissing))
        }
        GPU.metallib = library
        guard Device.defaultDevice().deviceType == .gpu else {
            throw StudioError("metal_unavailable", StudioMessage(.gpuMissing))
        }
        Memory.cacheLimit = 512 * 1_024 * 1_024
        model = try await Qwen3TTSModel.fromModelDirectory(directory)
        guard model.sampleRate == Clip.sampleRate else {
            throw StudioError("model_incompatible", StudioMessage(.unsupportedRate))
        }
    }

    func generate(_ request: SpeechRequest) async throws -> [Float] {
        try Task.checkCancellation()
        var audio: MaterializedArray?
        if let url = request.reference {
            if reference?.url != url {
                let (_, samples) = try loadAudioArray(from: url, sampleRate: model.sampleRate)
                reference = (url, samples)
            }
            audio = reference?.samples
        }
        let result = try await model.generate(
            text: request.text,
            voice: request.instruction,
            refAudio: audio,
            refText: request.transcript,
            language: request.language,
            generationParameters: model.defaultGenerationParameters
        )
        try Task.checkCancellation()
        return result.asArray(Float.self)
    }
}
