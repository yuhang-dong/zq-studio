import Foundation
import ZQCore

@main
struct WorkerMain {
    static func main() async {
        guard CommandLine.arguments.count == 2, let id = UUID(uuidString: CommandLine.arguments[1]) else { exit(64) }
        do {
            let studio = try Studio()
            try await studio.runJob(id) { directory in
                try await QwenEngine(directory: directory)
            }
        } catch {
            // Never write narration, model prompts, or arbitrary underlying errors.
            FileHandle.standardError.write(Data((StudioError.describe(error).code + "\n").utf8))
            exit(1)
        }
    }
}
