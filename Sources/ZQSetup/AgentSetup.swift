import Foundation
import ZQCore

package enum AgentStatus: Equatable, Sendable {
    case checking, unavailable, available, configured, moved(String), conflict, disabled, unreadable
    package var label: TextKey {
        switch self {
        case .checking: .checking
        case .unavailable: .noCLI
        case .available: .unconfigured
        case .configured: .configured
        case .moved: .moved
        case .conflict: .conflict
        case .disabled: .disabled
        case .unreadable: .cannotCheck
        }
    }
}

package enum AgentAction: Sendable {
    case inspect, install, remove, repair
}

/// Configuration is an explicit user action. Do not use successful detection,
/// registration or a recent handshake to infer that a conversation is listening.
package actor AgentSetup {
    private let home: URL
    private let server: URL
    private let root: URL
    private let environment: [String: String]
    private let search: [String]

    package init(paths: StudioPaths, server: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser,
                 environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.home = home
        self.server = server
        self.root = paths.root
        let options = [home.appending(path: ".local/bin").path, "/opt/homebrew/bin", "/usr/local/bin",
                       home.appending(path: ".npm-global/bin").path, "/Applications/Codex.app/Contents/Resources",
                       "/Applications/Claude.app/Contents/Resources", "/usr/bin", "/bin"]
        let existing = environment["PATH"]?.split(separator: ":").map(String.init).filter { $0.hasPrefix("/") } ?? []
        self.search = options + existing
        var env = environment
        env["PATH"] = (options + existing).joined(separator: ":")
        env["HOME"] = home.path
        self.environment = env
    }

    private func receipt(_ agent: Agent) -> URL { root.appending(path: "mcp-\(agent.id).path") }

    private func location(_ agent: Agent, custom: URL?) -> URL? {
        let urls = custom.map { [$0] } ?? search.map { URL(fileURLWithPath: $0).appending(path: agent.rawValue) }
        return urls.first { url in
            (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
                && FileManager.default.isExecutableFile(atPath: url.path)
        }
    }

    private func inspect(_ agent: Agent, cli: ClientCommand) throws -> AgentStatus {
        let registration: Registration
        switch agent {
        case .codex:
            let output = try cli.run(["mcp", "get", "zqstudio", "--json"])
            guard output.ok else {
                let message = String(decoding: output.bytes, as: UTF8.self)
                return message.contains("No MCP server named 'zqstudio' found") ? .available : .unreadable
            }
            guard let entry = try? JSONDecoder().decode(CodexEntry.self, from: output.bytes) else { return .unreadable }
            if !entry.enabled { return .disabled }
            if entry.customized { return .conflict }
            registration = entry.transport
        case .claude:
            // The Claude CLI's 'get' may actually start an unknown server.
            // Read only the user's mcpServers.zqstudio entry instead.
            let file: URL
            if let config = environment["CLAUDE_CONFIG_DIR"], config.hasPrefix("/") {
                file = URL(fileURLWithPath: config).appending(path: ".claude.json")
            } else {
                file = home.appending(path: ".claude.json")
            }
            if !FileManager.default.fileExists(atPath: file.path) { return .available }
            guard let config = try? JSONDecoder().decode(ClaudeFile.self, from: Data(contentsOf: file)) else {
                return .unreadable
            }
            guard let entry = config.mcpServers?.zqstudio else { return .available }
            registration = entry
        }
        guard registration.isPlainCommand, let command = registration.command else { return .conflict }
        if command == server.path { return .configured }
        if let prior = try? String(contentsOf: receipt(agent), encoding: .utf8),
           command == prior, !FileManager.default.fileExists(atPath: prior) {
            return .moved(prior)
        }
        return .conflict
    }

    package func perform(_ action: AgentAction, for agent: Agent, custom: URL? = nil) throws -> AgentStatus {
        guard let url = location(agent, custom: custom) else { return .unavailable }
        let cli = ClientCommand(executable: url, home: home, environment: environment)
        let status = try inspect(agent, cli: cli)
        let failure = StudioError("agent_config", StudioMessage(.verifyClient, agent.name), retryable: true,
                                  suggestion: StudioMessage(.checkClient))
        switch action {
        case .inspect: return status
        case .install:
            if status == .configured { return status }
            guard status == .available else { throw failure }
        case .remove:
            if status == .available { return status }
            guard status == .configured, try cli.run(agent.remove).ok,
                  try inspect(agent, cli: cli) == .available else { throw failure }
            if FileManager.default.fileExists(atPath: receipt(agent).path) {
                try FileManager.default.removeItem(at: receipt(agent))
            }
            return .available
        case .repair:
            guard case .moved = status else { throw failure }
        }
        guard FileManager.default.isExecutableFile(atPath: server.path) else {
            throw StudioError("bundle", StudioMessage(.missingServer))
        }
        if case .moved = status {
            guard try cli.run(agent.remove).ok else { throw failure }
        }
        do {
            guard try cli.run(agent.add(server.path)).ok,
                  try inspect(agent, cli: cli) == .configured else { throw failure }
        } catch {
            if case .moved(let old) = status, (try? inspect(agent, cli: cli)) == .available {
                guard (try? cli.run(agent.add(old)).ok) == true else {
                    throw StudioError("repair_failed", StudioMessage(.repairFailed), retryable: true,
                                      suggestion: StudioMessage(.reinstall))
                }
            }
            throw error
        }
        try server.path.write(to: receipt(agent), atomically: true, encoding: .utf8)
        return .configured
    }

    package nonisolated static func configuration(server: URL) throws -> String {
        let data = try JSONSerialization.data(
            withJSONObject: ["mcpServers": ["zqstudio": ["command": server.path, "args": []] as [String: Any]]],
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }
}
