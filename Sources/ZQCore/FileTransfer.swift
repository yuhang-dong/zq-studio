import Foundation

/// A serial URLSession delegate streams directly to disk. The only operation
/// from outside its delegate queue is URLSessionTask.cancel().
final class FileTransfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let destination: URL
    private let expected: Int64
    private let progress: @Sendable (Int64) throws -> Void
    private var offset: Int64
    private var file: FileHandle?
    private var error: Error?
    private var result: CheckedContinuation<Void, Error>?
    private var lastUpdate = ContinuousClock.now

    private init(destination: URL, bytes: Int64, progress: @escaping @Sendable (Int64) throws -> Void) {
        self.destination = destination
        self.expected = bytes
        self.progress = progress
        self.offset = destination.regularFileSize ?? 0
    }

    static func fetch(_ url: URL, destination: URL, bytes: Int64,
                      progress: @escaping @Sendable (Int64) throws -> Void) async throws {
        let target = FileTransfer(destination: destination, bytes: bytes, progress: progress)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 55
        config.timeoutIntervalForResource = 60 * 60 * 12
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config, delegate: target, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if target.offset > 0 { request.setValue("bytes=\(target.offset)-", forHTTPHeaderField: "Range") }
        // Install the continuation before cancelling a suspended task. A race
        // here can otherwise lose didCompleteWithError and strand the worker.
        let task = session.dataTask(with: request)
        let gate = TransferGate(task)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                target.result = c
                gate.start()
            }
        } onCancel: { gate.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        guard request.url?.scheme == "https" else { completionHandler(nil); return }
        var modified = request
        if offset > 0 { modified.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range") }
        completionHandler(modified)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        do {
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            switch http.statusCode {
            case 206:
                let range = http.value(forHTTPHeaderField: "Content-Range") ?? ""
                guard range.hasPrefix("bytes \(offset)-"), range.hasSuffix("/\(expected)") else {
                    throw StudioError("range", StudioMessage(.badRange), retryable: true)
                }
            case 200:
                offset = 0
            case 416:
                if destination.regularFileSize != nil { try FileManager.default.removeItem(at: destination) }
                throw StudioError("range", StudioMessage(.resumeRefused), retryable: true)
            case 403, 408, 429, 500...599:
                throw StudioError("http_retry", StudioMessage(.serviceBusy, http.statusCode),
                                  retryable: true, suggestion: StudioMessage(.resumeLater))
            default:
                throw StudioError("http", StudioMessage(.fetchFailed, http.statusCode),
                                  suggestion: StudioMessage(.checkNetwork))
            }
            let fd = open(destination.path, O_WRONLY | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
            let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            var st = stat()
            guard fstat(fd, &st) == 0, st.st_nlink == 1, st.st_mode & S_IFMT == S_IFREG,
                  offset == 0 || st.st_size == offset else {
                throw StudioError("invalid_target", StudioMessage(.changedDestination))
            }
            if offset == 0 { try output.truncate(atOffset: 0) }
            try output.seek(toOffset: UInt64(offset))
            file = output
            try progress(offset)
            completionHandler(.allow)
        } catch {
            self.error = error
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let file, error == nil else { return }
        do {
            guard offset + Int64(data.count) <= expected else { throw URLError(.dataLengthExceedsMaximum) }
            try file.write(contentsOf: data)
            offset += Int64(data.count)
            if ContinuousClock.now - lastUpdate > .milliseconds(350) {
                lastUpdate = .now
                try progress(offset)
            }
        } catch {
            self.error = error
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError taskError: Error?) {
        do {
            try file?.close()
            if let failure = error ?? taskError { throw failure }
            guard offset == expected else { throw URLError(.networkConnectionLost) }
            result?.resume()
        } catch {
            result?.resume(throwing: error)
        }
        result = nil
    }
}

private final class TransferGate: @unchecked Sendable {
    private let lock = NSLock()
    private let task: URLSessionTask
    private var started = false
    private var cancelled = false

    init(_ task: URLSessionTask) { self.task = task }

    func start() {
        lock.withLock {
            started = true
            task.resume()
            if cancelled { task.cancel() }
        }
    }

    func cancel() {
        lock.withLock {
            cancelled = true
            if started { task.cancel() }
        }
    }
}
