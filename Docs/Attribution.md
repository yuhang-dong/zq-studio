# Dependencies and credits

ZQStudio is a Swift application for Apple silicon. The [package manifest](../Package.swift) lists direct dependencies and [Package.resolved](../Package.resolved) pins the complete source graph. Distribution builds copy third-party license and notice files into `ZQStudio.app/Contents/Resources/Notices/`, including embedded MLX and C/C++ components.

- [MLX Swift](https://github.com/ml-explore/mlx-swift) provides the Apple GPU runtime.
- [MLX Audio Swift](https://github.com/Neywa-Labs/mlx-audio-swift) provides the Qwen3-TTS implementation used by the worker.
- The [MCP Swift SDK](https://github.com/modelcontextprotocol/swift-sdk) provides the server and stdio transport.

## Models and audio

Model weights download separately from Hugging Face. The [model catalog](../Sources/ZQCore/ModelCatalog.swift) specifies the exact repository revisions, file sizes and SHA-256 digests. Consult each model card and its terms before use.

| Model | Conversion |
| --- | --- |
| Qwen3-TTS VoiceDesign | [1.7B BF16](https://huggingface.co/mlx-community/Qwen3-TTS-12Hz-1.7B-VoiceDesign-bf16) |
| Qwen3-TTS Base | [1.7B BF16](https://huggingface.co/mlx-community/Qwen3-TTS-12Hz-1.7B-Base-bf16) |
| Qwen3-TTS Base Lite | [0.6B 8-bit](https://huggingface.co/mlx-community/Qwen3-TTS-12Hz-0.6B-Base-8bit) |

The [six samples](../Site/assets/samples/) are synthetic voices designed in ZQStudio with Qwen3-TTS VoiceDesign. The names identify generated samples. The website computes the waveforms from the WAV files during its build.

## Artwork and web assets

The [ZQStudio mark](../Resources/ZQStudio.svg) adapts the ZQ smile with a waveform. ImageGen was used for icon studies, interface studies and the cassette illustration. The Dock icon is rendered from the vector master. The website uses a WebP encoding of the cassette.

The website serves [Inter Tight](https://fontsource.org/fonts/inter-tight) locally from Fontsource 5.3.1 under the [SIL Open Font License](../Site/assets/type/OFL.txt). The GitHub link uses the mark from [Primer Octicons](https://github.com/primer/octicons) 19.44.0 with its [MIT notice](../Site/assets/octicons-license.txt).
