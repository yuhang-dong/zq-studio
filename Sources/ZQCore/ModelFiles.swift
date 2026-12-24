import Foundation
import CryptoKit

package struct ModelInfo: Codable, Sendable, Identifiable {
    package let id: ModelID
    package let repository: String
    package let revision: String
    package let installed: Bool
    package let bytes: Int64
    package let remainingBytes: Int64
    package let reclaimableBytes: Int64
    package let filesPresent: Bool
    package let purpose: String
    package let precision: String
}

package struct ModelFiles: Sendable {
    private let paths: StudioPaths
    private var fm: FileManager { .default }

    package init(paths: StudioPaths) { self.paths = paths }

    private func marker(in dir: URL) -> URL { dir.appending(path: ".verified-version") }

    /// Users can reveal this folder in Finder. Never load extra weights from
    /// it, recursively remove their files, or follow a substituted symlink.
    private func checkContents(_ id: ModelID, in root: URL) throws {
        guard fm.fileExists(atPath: root.path) else { return }
        let permitted = Set(id.spec.files.map(\.path)).union(["tokenizer.json", ".verified-version"])
        let error = StudioError("model_directory_changed", StudioMessage(.extraFiles),
                                retryable: true, suggestion: StudioMessage(.moveFiles, root.lastPathComponent))
        func check(_ dir: URL, prefix: String) throws {
            var st = stat()
            guard lstat(dir.path, &st) == 0, st.st_mode & S_IFMT == S_IFDIR else { throw error }
            for file in try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                let name = file.lastPathComponent
                let path = prefix + name
                if path == "speech_tokenizer" {
                    try check(file, prefix: "speech_tokenizer/")
                } else {
                    let scratch = name.hasPrefix(".link-") && UUID(uuidString: String(name.dropFirst(6))) != nil
                    guard permitted.contains(path) || name == ".DS_Store" || scratch,
                          file.regularFileSize != nil else { throw error }
                }
            }
        }
        try check(root, prefix: "")
    }

    /// File size alone cannot spot post-install edits. Check modification
    /// stamps against the receipt, written only after hashing and model load.
    /// Re-install always checks the full SHA-256, including reused files.
    private func receipt(_ id: ModelID) -> timespec? {
        let directory = paths.installed(id)
        let url = marker(in: directory)
        var st = stat()
        guard lstat(directory.path, &st) == 0, st.st_mode & S_IFMT == S_IFDIR,
              lstat(url.path, &st) == 0, st.st_mode & S_IFMT == S_IFREG,
              st.st_size == id.spec.revision.utf8.count,
              (try? String(contentsOf: url, encoding: .utf8)) == id.spec.revision else { return nil }
        return st.st_mtimespec
    }

    private func unchanged(_ file: URL, bytes: Int64?, through date: timespec) -> Bool {
        var st = stat()
        guard lstat(file.path, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_size > 0,
              bytes == nil || bytes == st.st_size else { return false }
        let modified = st.st_mtimespec
        return modified.tv_sec < date.tv_sec ||
               (modified.tv_sec == date.tv_sec && modified.tv_nsec <= date.tv_nsec)
    }

    package func isInstalled(_ id: ModelID) -> Bool {
        let spec = id.spec
        let dir = paths.installed(id)
        var folder = stat()
        guard let stamp = receipt(id), (try? checkContents(id, in: dir)) != nil,
              lstat(dir.appending(path: "speech_tokenizer").path, &folder) == 0, folder.st_mode & S_IFMT == S_IFDIR,
              unchanged(dir.appending(path: "tokenizer.json"), bytes: nil, through: stamp) else { return false }
        return spec.files.allSatisfy { unchanged(dir.appending(path: $0.path), bytes: $0.bytes, through: stamp) }
    }

    private func reusableFile(_ asset: Asset, for id: ModelID) -> URL? {
        // Also reuse undamaged files of the model being repaired.
        for candidate in [id] + ModelID.allCases.filter({ $0 != id }) {
            let spec = candidate.spec
            guard let match = spec.files.first(where: { $0.sha256 == asset.sha256 }),
                  let stamp = receipt(candidate) else { continue }
            let location = paths.installed(candidate).appending(path: match.path)
            if unchanged(location, bytes: asset.bytes, through: stamp) { return location }
        }
        return nil
    }

    package func info(_ id: ModelID) -> ModelInfo {
        let spec = id.spec
        let installed = isInstalled(id)
        var remaining: Int64 = 0
        var owned: Int64 = 0
        for asset in spec.files {
            let pending = paths.partial(id).appending(path: asset.path)
            let actual = paths.installed(id).appending(path: asset.path)
            if !installed, reusableFile(asset, for: id) == nil {
                remaining += max(0, asset.bytes - (pending.regularFileSize ?? 0))
            }
            for file in [pending, actual] {
                var st = stat()
                if lstat(file.path, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_nlink == 1 {
                    owned += st.st_size
                }
            }
        }
        owned += paths.installed(id).appending(path: "tokenizer.json").regularFileSize ?? 0
        return ModelInfo(id: id, repository: spec.repository, revision: spec.revision, installed: installed,
                         bytes: spec.bytes, remainingBytes: remaining, reclaimableBytes: owned,
                         filesPresent: fm.fileExists(atPath: paths.installed(id).path) ||
                             fm.fileExists(atPath: paths.partial(id).path),
                         purpose: id.purpose, precision: id.precision)
    }

    package func estimate(_ ids: Set<ModelID>) -> Int64 {
        var byHash: [String: Int64] = [:]
        for id in ids where !isInstalled(id) {
            for asset in id.spec.files where reusableFile(asset, for: id) == nil {
                let pending = paths.partial(id).appending(path: asset.path).regularFileSize ?? 0
                let bytes = max(0, asset.bytes - pending)
                byHash[asset.sha256] = min(byHash[asset.sha256] ?? bytes, bytes)
            }
        }
        return byHash.values.reduce(0,+)
    }

    /// Staging and final directories are on the same volume. Only the worker
    /// holding the transfer lock may fill a staging directory.
    package func prepare(_ id: ModelID, progress: @escaping @Sendable (Int64, Int64) throws -> Void) async throws -> URL {
        let spec = id.spec
        let directory = paths.partial(id)
        try directory.requirePrivateDirectory()
        try checkContents(id, in: directory)
        try checkContents(id, in: paths.installed(id))
        let generated = directory.appending(path: "tokenizer.json")
        if fm.fileExists(atPath: generated.path) {
            // Always rebuild the local text tokenizer from the checked assets.
            try fm.removeItem(at: generated)
        }
        let need = info(id).remainingBytes
        let available = try directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
        if let available, need + 200_000_000 > available {
            let shortfall = ByteCountFormatter.string(fromByteCount: need + 200_000_000 - available, countStyle: .file)
            throw StudioError("disk_full", StudioMessage(.diskShortfall, shortfall), retryable: true, suggestion: StudioMessage(.freeSpace))
        }
        var verified: Int64 = 0
        for asset in spec.files {
            try Task.checkCancellation()
            let dest = directory.appending(path: asset.path)
            try dest.deletingLastPathComponent().requirePrivateDirectory()
            try reuseSharedAsset(asset, for: id, at: dest)
            let base = verified
            let url = spec.remote.appending(path: asset.path)
            try await Self.fetch(asset, from: url, to: dest) { count in
                try progress(base + count, spec.bytes)
            }
            verified += asset.bytes
            try progress(verified, spec.bytes)
        }
        return directory
    }

    private func reuseSharedAsset(_ asset: Asset, for id: ModelID, at destination: URL) throws {
        guard let source = reusableFile(asset, for: id) else { return }
        // A different model may have finished while this download was paused.
        // Only replace a partial file with a verified link, never mutate a link.
        let temporary = destination.deletingLastPathComponent().appending(path: ".link-" + UUID().uuidString)
        do { try fm.linkItem(at: source, to: temporary) }
        catch { return } // A simultaneous removal can unlink the source.
        defer { if fm.fileExists(atPath: temporary.path) { try? fm.removeItem(at: temporary) } }
        if let _ = destination.regularFileSize {
            var linked = stat(), staged = stat()
            if lstat(temporary.path, &linked) == 0, lstat(destination.path, &staged) == 0,
               staged.st_ino == linked.st_ino, staged.st_dev == linked.st_dev { return }
            guard try Self.digest(temporary) == asset.sha256 else { return }
        }
        guard rename(temporary.path, destination.path) == 0 else {
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
    }

    static func fetch(_ file: Asset, from url: URL, to destination: URL,
                      progress: @escaping @Sendable (Int64) throws -> Void) async throws {
        for attempt in 0...4 {
            try Task.checkCancellation()
            do {
                // Never append to an invalid link, or modify a shared file in place.
                let size = destination.regularFileSize ?? 0
                if size > file.bytes { try FileManager.default.removeItem(at: destination) }
                if size != file.bytes {
                    try await FileTransfer.fetch(url, destination: destination, bytes: file.bytes, progress: progress)
                }
                try Task.checkCancellation()
                if destination.regularFileSize == file.bytes, try digest(destination) == file.sha256 { return }
                try FileManager.default.removeItem(at: destination)
                throw StudioError("checksum", StudioMessage(.checksumFailed, file.path), retryable: true)
            } catch {
                try Task.checkCancellation()
                let failure = StudioError.describe(error)
                guard attempt < 4, failure.retryable,
                      ["network", "http_retry", "checksum", "range"].contains(failure.code) else { throw error }
                try await Task.sleep(for: .seconds(1 << attempt))
            }
        }
    }

    static func digest(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 4 * 1_024 * 1_024), !data.isEmpty {
            try Task.checkCancellation()
            hash.update(data: data)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    func publish(_ id: ModelID) throws {
        let staged = paths.partial(id)
        let installed = paths.installed(id)
        try checkContents(id, in: staged)
        try checkContents(id, in: installed)
        guard (staged.appending(path: "tokenizer.json").regularFileSize ?? 0) > 0 else {
            throw StudioError("tokenizer_missing", StudioMessage(.vocabularyFailure), retryable: true)
        }
        try id.spec.revision.write(to: marker(in: staged), atomically: true, encoding: .utf8)
        if fm.fileExists(atPath: installed.path) {
            _ = try fm.replaceItemAt(installed, withItemAt: staged)
        } else {
            try fm.moveItem(at: staged, to: installed)
        }
    }

    func remove(_ id: ModelID) throws {
        try checkContents(id, in: paths.installed(id))
        try checkContents(id, in: paths.partial(id))
        for url in [paths.installed(id), paths.partial(id)] where fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }
    }

    func discardPartial(_ id: ModelID) throws {
        let directory = paths.partial(id)
        try checkContents(id, in: directory)
        if fm.fileExists(atPath: directory.path) { try fm.removeItem(at: directory) }
    }
}
