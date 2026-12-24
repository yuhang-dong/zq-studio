import Foundation
import MCP
import ZQCore

package func serve(_ studio: Studio) async throws {
    let server = Server(name: "zqstudio", version: "0.1.0", instructions: """
        Local ZQStudio audio runtime for Apple Silicon. You write the script and provide voice descriptions.
        Check list_models and list_voices. Design original candidates with design_voices or use synthesize with a voiceId.
        Generation is asynchronous: poll get_job, then get_review. Reuse a requestId on transport retries.
        For human review use open_review only when requested, then read selections and local comments with
        get_review or wait_for_review. Saving feedback does not trigger a new conversation. Preserve lineId and
        pass the latest change on edits. Never claim human approval without an explicit decision.
        Use the resulting WAV path in the user's editing tool. Projects live in the editor.
        """)
    await AudioTools(studio: studio).register(on: server)
    try await server.start(transport: StdioTransport())
    try await server.waitUntilFinished()
}

struct AudioTools: Sendable {
    let studio: Studio
    var results: Results { Results(studio: studio) }

    func register(on server: Server) async {
        await addRuntimeTools(to: server)
        await addVoiceTools(to: server)
        await addReviewTools(to: server)
    }

    func add(_ server: Server, _ name: String, _ description: String, _ fields: [String: Field] = [:],
             required: [String] = [], read: Bool = false, destructive: Bool = false, network: Bool = false,
             run: @escaping @Sendable (Inputs) async throws -> Value) async {
        let tool = Tool(name: name, description: description, inputSchema: Field.object(fields, required),
                        annotations: [.readOnly(read), .destructive(destructive), .openWorld(network)])
        await server.addTool(tool) { arguments, _ in
            do {
                try Field.validate(arguments, fields, required)
                return try .response(await run(Inputs(raw: arguments)))
            } catch {
                if Task.isCancelled { throw CancellationError() }
                return try .response(["error": try Value(encoding: StudioError.describe(error).wire)], failed: true)
            }
        }
    }
}
