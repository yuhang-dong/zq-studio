import Foundation
import Testing
import ZQSetup
@testable import ZQCore

struct AgentSetupTests {
    @Test("同名 Claude 服务属于别的程序时，安装、修复和删除都必须原样保留用户配置")
    func conflictProtection() async throws {
        let scene = try Scenario()
        let config = scene.folder.appending(path: ".claude.json")
        let raw = Data(#"{"mcpServers":{"zqstudio":{"command":"/opt/other","args":[]}}}"#.utf8)
        try raw.write(to: config)
        let setup = AgentSetup(paths: scene.paths, server: scene.folder.appending(path: "zqstudio-mcp"),
                               home: scene.folder, environment: [:])
        let executable = URL(fileURLWithPath: "/usr/bin/false")
        let status = try await setup.perform(.inspect, for: .claude, custom: executable)
        #expect(status == .conflict)
        for action in [AgentAction.install, .repair, .remove] {
            await #expect(throws: StudioError.self) {
                try await setup.perform(action, for: .claude, custom: executable)
            }
            #expect(try Data(contentsOf: config) == raw)
        }
    }

    @Test("手动配置将带空格和引号的应用路径作为单一命令，不经 shell 解析")
    func manualConfig() throws {
        let server = URL(fileURLWithPath: "/Users/person/应用程序/ZQ \"Studio\".app/Contents/MacOS/zqstudio-mcp")
        let json = try AgentSetup.configuration(server: server)
        let parsed = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let servers = try #require(parsed["mcpServers"] as? [String: [String: Any]])
        let item = try #require(servers["zqstudio"])
        #expect(item["command"] as? String == server.path)
        #expect((item["args"] as? [String]) == [])
    }

    @Test("用已安装的官方客户端在临时用户目录执行添加、重复安装、应用移动后修复和移除",
          .enabled(if: ProcessInfo.processInfo.environment["ZQSTUDIO_TEST_AGENTS"] == "1",
                   "需要已安装的 Codex 与 Claude Code CLI。请设置 ZQSTUDIO_TEST_AGENTS=1 后运行。"),
          arguments: Agent.allCases)
    func vendorCLI(agent: Agent) async throws {
        let scene = try Scenario()
        let fm = FileManager.default
        let base = scene.paths.root
        let cliHome = base.appending(path: "Mock Home")
        let config = cliHome.appending(path: "config")
        try fm.createDirectory(at: config, withIntermediateDirectories: true)
        let env = [
            "HOME": cliHome.path, "CODEX_HOME": config.path, "CLAUDE_CONFIG_DIR": config.path,
            "PATH": ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin",
            "DISABLE_AUTOUPDATER": "1", "DISABLE_TELEMETRY": "1", "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1"
        ]
        let known = fm.homeDirectoryForCurrentUser.appending(path: ".local/bin/\(agent.rawValue)")
        let custom = fm.isExecutableFile(atPath: known.path) ? known : nil
        let original = base.appending(path: "ZQStudio v1").appending(path: "zqstudio-mcp")
        let moved = base.appending(path: "移动后的目录").appending(path: "zqstudio-mcp")
        // The CLI should only store this path. It must not invoke the server.
        try fm.createDirectory(at: original.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: original, withDestinationURL: URL(fileURLWithPath: "/usr/bin/false"))
        let setup = AgentSetup(paths: scene.paths, server: original, home: cliHome, environment: env)
        #expect(try await setup.perform(.inspect, for: agent, custom: custom) == .available)
        #expect(try await setup.perform(.install, for: agent, custom: custom) == .configured)
        #expect(try await setup.perform(.install, for: agent, custom: custom) == .configured)
        let file = config.appending(path: agent == .claude ? ".claude.json" : "config.toml")
        #expect(try String(contentsOf: file, encoding: .utf8).contains("zqstudio-mcp"))
        try fm.moveItem(at: original, to: moved)
        let relocated = AgentSetup(paths: scene.paths, server: moved, home: cliHome, environment: env)
        #expect(try await relocated.perform(.inspect, for: agent, custom: custom) == .moved(original.path))
        #expect(try await relocated.perform(.repair, for: agent, custom: custom) == .configured)
        #expect(try await relocated.perform(.remove, for: agent, custom: custom) == .available)
        #expect(try await relocated.perform(.inspect, for: agent, custom: custom) == .available)
    }
}
