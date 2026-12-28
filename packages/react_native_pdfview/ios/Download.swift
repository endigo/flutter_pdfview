import CryptoKit
import Foundation

typealias DownloadProgress = @Sendable (Int64, Int64, String) -> Void

struct NetworkSource: Decodable {
    let uri: String
    let headers: [String: String]
    let cache: Bool
}

func sameOrigin(_ from: URL, _ to: URL) -> Bool {
    func port(_ url: URL) -> Int { url.port ?? (url.scheme?.lowercased() == "https" ? 443 : 80) }
    return from.scheme?.lowercased() == to.scheme?.lowercased()
        && from.host?.lowercased() == to.host?.lowercased() && port(from) == port(to)
}

private func digest(_ value: String) -> String {
    SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
}

private let stagingFolder = FileManager.default.temporaryDirectory
    .appendingPathComponent("fpv-staging", isDirectory: true)

/// Runs once, before this process has downloads of its own that could look abandoned.
private let removeAbandonedDownloads: Void = {
    let fm = FileManager.default
    let abandoned = Date(timeIntervalSinceNow: -3600)
    let files = try? fm.contentsOfDirectory(at: stagingFolder, includingPropertiesForKeys: [.contentModificationDateKey])
    for file in files ?? [] {
        let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        if let modified, modified < abandoned { try? fm.removeItem(at: file) }
    }
}()

func stagingFile() throws -> URL {
    _ = removeAbandonedDownloads
    try FileManager.default.createDirectory(at: stagingFolder, withIntermediateDirectories: true)
    return stagingFolder.appendingPathComponent(UUID().uuidString)
}

private final class Transfer: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let source: NetworkSource
    private let validators: CacheEntry?
    private let progress: DownloadProgress
    private let limit: Int64 = 1 << 30
    private let lock = NSLock()
    private var trusted = true
    private var continuation: CheckedContinuation<(HTTPURLResponse, Result<URL, Error>), Error>?
    private var lastUpdate = DispatchTime.now().uptimeNanoseconds
    private var tooLarge = false
    private var downloaded: Result<URL, Error>?

    init(_ source: NetworkSource, validators: CacheEntry?, progress: @escaping DownloadProgress) {
        self.source = source
        self.validators = validators
        self.progress = progress
    }

    private func request(for url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        guard trusted else { return request }
        for (name, value) in source.headers { request.setValue(value, forHTTPHeaderField: name) }
        if source.cache {
            let sent = validators?.resource == digest(url.absoluteString) ? validators : nil
            request.setValue(sent?.etag, forHTTPHeaderField: "If-None-Match")
            request.setValue(sent?.modified, forHTTPHeaderField: "If-Modified-Since")
        }
        return request
    }

    /// The response is also returned when its body did not arrive.
    func run(_ url: URL) async throws -> (HTTPURLResponse, Result<URL, Error>) {
        try Task.checkCancellation()
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        let task = session.downloadTask(with: request(for: url))
        defer { session.finishTasksAndInvalidate() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { callback in
                lock.withLock { continuation = callback }
                if Task.isCancelled { task.cancel() } else { task.resume() }
            }
        } onCancel: {
            if self.lock.withLock({ self.continuation != nil }) { task.cancel() }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        guard let from = response.url, let to = request.url,
              to.scheme?.lowercased() == "https" ||
                (from.scheme?.lowercased() == "http" && to.scheme?.lowercased() == "http") else {
            return completionHandler(nil)
        }
        trusted = trusted && sameOrigin(from, to)
        completionHandler(self.request(for: to))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytes: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite total: Int64) {
        if max(total, totalBytesWritten) > limit {
            tooLarge = true
            downloadTask.cancel()
        } else {
            let now = DispatchTime.now().uptimeNanoseconds
            if now - lastUpdate >= 80_000_000 || totalBytesWritten == bytes {
                progress(totalBytesWritten, total, "downloading")
                lastUpdate = now
            }
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        downloaded = Result {
            let file = try stagingFile()
            try FileManager.default.moveItem(at: location, to: file)
            return file
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let callback = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        let failure = tooLarge ? PdfFailure("tooLarge", "PDF exceeds 1 GiB") : error
        if failure != nil, let file = try? downloaded?.get() { try? FileManager.default.removeItem(at: file) }
        guard let http = task.response as? HTTPURLResponse else {
            callback?.resume(throwing: failure ?? PdfFailure("network", "Missing response"))
            return
        }
        let body = failure.map(Result.failure) ?? downloaded ?? .failure(PdfFailure("network", "Missing PDF"))
        if http.statusCode == 304 && !trusted {
            if let file = try? body.get() { try? FileManager.default.removeItem(at: file) }
            callback?.resume(throwing: PdfFailure("network", "Cross-origin validation"))
        } else {
            callback?.resume(returning: (http, body))
        }
    }
}

private extension HTTPURLResponse {
    var noStore: Bool {
        value(forHTTPHeaderField: "Cache-Control")?.split(separator: ",").contains {
            $0.trimmingCharacters(in: .whitespaces).lowercased() == "no-store"
        } == true
    }
}

private struct CacheEntry: Codable {
    let generation: UUID
    let resource: String
    let etag: String?
    let modified: String?

    var name: String { generation.uuidString + ".pdf" }

    static func load(_ index: URL) -> CacheEntry? {
        guard let data = try? Data(contentsOf: index) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
}

private struct DiskCache {
    private static let lock = NSLock()
    private static let budget = 128 * 1024 * 1024
    private static var removals = [URL: Int]()
    private let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("fpv-downloads", isDirectory: true)
    private let index: URL
    private let removalsAtStart: Int?

    init(_ identity: String) {
        let index = folder.appendingPathComponent(digest(identity) + ".json")
        self.index = index
        removalsAtStart = Self.lock.withLock { Self.removals[index] }
    }

    var validators: CacheEntry? {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        guard let saved = CacheEntry.load(index), saved.etag != nil || saved.modified != nil,
              FileManager.default.fileExists(atPath: folder.appendingPathComponent(saved.name).path) else { return nil }
        return saved
    }

    func evict(_ generation: UUID? = nil) {
        Self.lock.withLock {
            let saved = CacheEntry.load(index)
            if generation == nil || generation == saved?.generation { remove(saved) }
        }
    }

    private func remove(_ entry: CacheEntry?) {
        let fm = FileManager.default
        Self.removals[index, default: 0] += 1
        try? fm.removeItem(at: index)
        if let entry { try? fm.removeItem(at: folder.appendingPathComponent(entry.name)) }
    }

    func read<T>(expected: UUID? = nil, noStore: Bool = false, progress: DownloadProgress,
                 open: (URL, Bool) throws -> T) throws -> T? {
        let snapshot: (T, Int)? = try Self.lock.withLock {
            guard let saved = CacheEntry.load(index), expected == nil || expected == saved.generation else { return nil }
            defer { if noStore { remove(saved) } }
            let file = folder.appendingPathComponent(saved.name)
            guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return nil }
            let result = try open(file, false)
            if !noStore { try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path) }
            return (result, size)
        }
        guard let (result, size) = snapshot else { return nil }
        progress(Int64(size), Int64(size), expected == nil ? "offline" : "validated")
        return result
    }

    func store(_ temp: URL, length: Int, response: HTTPURLResponse) throws {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        let fm = FileManager.default
        guard Self.removals[index] == removalsAtStart else { return }
        guard length <= Self.budget, !response.noStore else {
            remove(CacheEntry.load(index))
            return
        }
        guard let url = response.url else { return }
        let entry = CacheEntry(generation: UUID(), resource: digest(url.absoluteString),
                               etag: response.value(forHTTPHeaderField: "ETag"),
                               modified: response.value(forHTTPHeaderField: "Last-Modified"))
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(entry.name)
        try fm.moveItem(at: temp, to: file)
        do {
            try JSONEncoder().encode(entry).write(to: index, options: .atomic)
        } catch {
            try? fm.removeItem(at: file)
            throw error
        }
        try trim(keeping: entry, length: length)
    }

    private func trim(keeping newest: CacheEntry, length: Int) throws {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        let files = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))
        var indices = [String: URL]()
        for url in files where url.pathExtension == "json" {
            if let entry = CacheEntry.load(url), fm.fileExists(atPath: folder.appendingPathComponent(entry.name).path) {
                indices[entry.name] = url
            } else {
                try? fm.removeItem(at: url)
            }
        }
        let entries = try files.filter { $0.pathExtension == "pdf" && $0.lastPathComponent != newest.name }
            .map { ($0, try $0.resourceValues(forKeys: keys)) }
            .sorted { ($0.1.contentModificationDate ?? .distantPast) > ($1.1.contentModificationDate ?? .distantPast) }
        var total = length
        var count = 1
        for (file, info) in entries {
            guard let owner = indices[file.lastPathComponent] else {
                try? fm.removeItem(at: file)
                continue
            }
            total += info.fileSize ?? 0
            count += 1
            if count > 16 || total > Self.budget {
                try? fm.removeItem(at: owner)
                try? fm.removeItem(at: file)
            }
        }
    }
}

func downloadPDF<T>(_ source: NetworkSource, identity: String, progress: @escaping DownloadProgress,
                    open: (URL, Bool) throws -> T) async throws -> T {
    guard let url = URL(string: source.uri), ["http", "https"].contains(url.scheme?.lowercased()) else {
        throw PdfFailure("argument", "Invalid network source")
    }
    let cache = source.cache ? DiskCache(identity) : nil
    func offlineCopy() throws -> T {
        try Task.checkCancellation()
        if let old = try cache?.read(progress: progress, open: open) { return old }
        throw PdfFailure("network", "Could not download PDF")
    }
    var validators = cache?.validators
    while true {
        let http: HTTPURLResponse
        let body: Result<URL, Error>
        do {
            (http, body) = try await Transfer(source, validators: validators, progress: progress).run(url)
        } catch let failure as PdfFailure {
            throw failure
        } catch {
            return try offlineCopy()
        }
        defer { if let file = try? body.get() { try? FileManager.default.removeItem(at: file) } }
        let confirmed = http.statusCode == 304 && validators?.resource == http.url.map { digest($0.absoluteString) }
            ? validators : nil
        guard http.statusCode == 200 || confirmed != nil else {
            try Task.checkCancellation()
            throw PdfFailure("network", "HTTP \(http.statusCode)")
        }
        if http.statusCode == 200, http.noStore { cache?.evict() }
        let file: URL
        do {
            try Task.checkCancellation()
            file = try body.get()
        } catch {
            if http.noStore, let confirmed { cache?.evict(confirmed.generation) }
            if let failure = error as? PdfFailure { throw failure }
            return try offlineCopy()
        }
        if let confirmed {
            if let old = try cache?.read(expected: confirmed.generation, noStore: http.noStore,
                                         progress: progress, open: open) { return old }
            validators = nil
            continue
        }
        let length = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        let result = try open(file, cache == nil)
        try Task.checkCancellation()
        try? cache?.store(file, length: length, response: http)
        progress(Int64(length), Int64(length), "downloaded")
        return result
    }
}
