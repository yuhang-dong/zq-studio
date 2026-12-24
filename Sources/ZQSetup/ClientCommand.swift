import Foundation
import ZQCore

package enum Agent: String, CaseIterable, Sendable, Identifiable {
    case codex, claude
    package var id: String { rawValue }
    package var name: String { self == .codex ? "Codex" : "Claude Code" }

    func add(_ path: String) -> [String] {
        switch self {
        case .codex: ["mcp", "add", "zqstudio", "--", path]
        case .claude: ["mcp", "add", "--scope", "user", "--transport", "stdio", "zqstudio", "--", path]
        }
    }

    var remove: [String] {
        switch self {
        case .codex: ["mcp", "remove", "zqstudio"]
        case .claude: ["mcp", "remove", "--scope", "user", "zqstudio"]
        }
    }
}

struct ClientCommand: Sendable {
    let executable: URL
    let home: URL
    let environment: [String: String]

    struct Output {
        let ok: Bool
        let bytes: Data
    }

    /// Run only the chosen executable, with literal arguments, away from any
    /// working project's .mcp.json. Never forward CLI diagnostics to user logs.
    func run(_ args: [String]) throws -> Output {
        let process = Process()
        process.executableURL = executable
        process.arguments = args
        process.currentDirectoryURL = home
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        // An anonymous file avoids pipe deadlocks if a CLI emits a large warning.
        let location = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let fd = open(location.path, O_CREAT | O_EXCL | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? output.close() }
        guard unlink(location.path) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        process.standardOutput = output
        process.standardError = output
        let ended = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in ended.signal() }
        try process.run()
        guard ended.wait(timeout: .now() + 15) == .success else {
            if process.isRunning { process.terminate() }
            throw StudioError("agent_timeout", StudioMessage(.timeout), retryable: true,
                              suggestion: StudioMessage(.checkTerminal))
        }
        try output.seek(toOffset: 0)
        let bytes = try output.read(upToCount: 1_048_576) ?? Data()
        return Output(ok: process.terminationStatus == 0, bytes: bytes)
    }
}

struct Registration: Decodable {
    var type: String?
    var command: String?
    var args: [String]?
    var env: [String: String]?
    var env_vars: [String]?
    var cwd: String?

    var isPlainCommand: Bool {
        (type ?? "stdio") == "stdio" && command?.hasPrefix("/") == true &&
        (args ?? []).isEmpty && (env ?? [:]).isEmpty && (env_vars ?? []).isEmpty && cwd == nil
    }
}

struct CodexEntry: Decodable {
    let enabled: Bool
    let transport: Registration
    let enabled_tools: [String]?
    let disabled_tools: [String]?
    let startup_timeout_sec: Double?
    let tool_timeout_sec: Double?

    var customized: Bool {
        enabled_tools != nil || disabled_tools != nil || startup_timeout_sec != nil || tool_timeout_sec != nil
    }
}

struct ClaudeFile: Decodable {
    struct Servers: Decodable { let zqstudio: Registration? }
    let mcpServers: Servers?
}
