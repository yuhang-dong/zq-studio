import Foundation

package struct StudioError: Error, LocalizedError, Codable, Sendable {
    package let code: String
    package let message: String
    package let retryable: Bool
    package let suggestion: String?
    private let messageText: StudioMessage?
    private let suggestionText: StudioMessage?

    package init(_ code: String, _ message: String, retryable: Bool = false, suggestion: String? = nil) {
        self.code = code
        self.message = message
        self.retryable = retryable
        self.suggestion = suggestion
        self.messageText = nil
        self.suggestionText = nil
    }

    package init(_ code: String, _ message: StudioMessage, retryable: Bool = false, suggestion: StudioMessage? = nil) {
        self.code = code
        self.message = message.english
        self.retryable = retryable
        self.suggestion = suggestion?.english
        self.messageText = message
        self.suggestionText = suggestion
    }

    package func message(in language: AppLanguage) -> String {
        messageText?.rendered(in: language, fallback: message) ?? message
    }

    package func suggestion(in language: AppLanguage) -> String? {
        guard let suggestion else { return nil }
        return suggestionText?.rendered(in: language, fallback: suggestion) ?? suggestion
    }

    /// Keep private localization metadata out of the MCP response.
    package var wire: Self { Self(code, message, retryable: retryable, suggestion: suggestion) }
    package var errorDescription: String? { message }
    package var recoverySuggestion: String? { suggestion }

    package static func describe(_ error: Error) -> Self {
        if let error = error as? Self { return error }
        if let error = error as? URLError {
            return .init("network", StudioMessage(.networkFailure, error.errorCode), retryable: true,
                         suggestion: StudioMessage(.networkRecovery))
        }
        if error is CancellationError { return .init("cancelled", StudioMessage(.operationCanceled), retryable: true) }
        if (error as? CocoaError)?.code == .fileWriteOutOfSpace {
            return .init("disk_full", StudioMessage(.diskFull), retryable: true, suggestion: StudioMessage(.freeAndRetry))
        }
        let code = (error as NSError).code
        return .init("operation_failed", StudioMessage(.operationFailed, code), retryable: true,
                     suggestion: StudioMessage(.retryOperation))
    }
}

package struct StudioPaths: Sendable {
    package let root: URL
    package var models: URL { root.appending(path: "Models") }
    package var audio: URL { root.appending(path: "Audio") }
    var database: URL { root.appending(path: "Studio.sqlite3") }
    var locks: URL { root.appending(path: "Locks") }
    var pending: URL { root.appending(path: "Transfers") }
    var staging: URL { root.appending(path: "Rendering") }

    package init(root: URL? = nil) throws {
        let fm = FileManager.default
        let location: URL
        if let root {
            location = root
        } else if let custom = ProcessInfo.processInfo.environment["ZQSTUDIO_HOME"], custom.hasPrefix("/") {
            location = URL(fileURLWithPath: custom, isDirectory: true)
        } else {
            location = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                  appropriateFor: nil, create: true).appending(path: "ZQStudio")
        }
        // Resolve the macOS /var → /private/var alias on the trusted root
        // only. Keep SQLITE_OPEN_NOFOLLOW on the database itself.
        try location.requirePrivateDirectory()
        // URL.resolvingSymlinksInPath() on macOS rewrites /private/var
        // back to /var. SQLite needs the actual POSIX path here.
        guard let canonical = realpath(location.path, nil) else {
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
        defer { free(canonical) }
        self.root = URL(fileURLWithPath: String(cString: canonical), isDirectory: true)
        for url in [models, audio, locks, pending, staging] {
            try url.requirePrivateDirectory()
        }
    }

    package func installed(_ id: ModelID) -> URL { models.appending(path: id.rawValue) }
    package func partial(_ id: ModelID) -> URL { pending.appending(path: id.rawValue + "-" + id.spec.revision) }
    package func file(_ clip: Clip) -> URL {
        audio.appending(path: clip.group.uuidString).appending(path: clip.id.uuidString + ".wav")
    }
    package static func sibling(_ name: String) throws -> URL {
        guard let executable = Bundle.main.executableURL else {
            throw StudioError("bundle", StudioMessage(.executableMissing))
        }
        let url = executable.resolvingSymlinksInPath().deletingLastPathComponent().appending(path: name)
        guard FileManager.default.isExecutableFile(atPath: url.path) else {
            throw StudioError("bundle", StudioMessage(.helperMissing, name))
        }
        return url
    }
}

extension URL {
    var regularFileSize: Int64? {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        return info.st_size
    }

    func requirePrivateDirectory() throws {
        try FileManager.default.createDirectory(at: self, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        guard try resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey]).isSymbolicLink != true else {
            throw StudioError("invalid_directory", StudioMessage(.noModelSymlinks))
        }
    }
}

/// All workers are individual processes. These kernel locks disappear even if a native
/// inference kernel aborts, unlike a PID or a persistent "is running" preference.
final class Lease: Sendable {
    private let fd: Int32

    init?(_ file: URL) throws {
        let handle = open(file.path, O_CLOEXEC | O_RDWR | O_CREAT | O_NOFOLLOW, 0o600)
        guard handle >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        if flock(handle, LOCK_EX | LOCK_NB) != 0 {
            let result = errno
            close(handle)
            if result == EWOULDBLOCK { return nil }
            throw POSIXError(.init(rawValue: result) ?? .EIO)
        }
        self.fd = handle
    }

    deinit { close(fd) }
}

package struct Clip: Identifiable, Hashable, Codable, Sendable {
    package let id: UUID
    let group: UUID
    package let frames: Int
    package let peaks: [UInt8]
    package static let sampleRate = 24_000
    package var duration: Double { Double(frames) / Double(Self.sampleRate) }
}
