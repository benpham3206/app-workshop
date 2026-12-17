#if MODULE_ARTICLES
import CryptoKit
import Foundation

nonisolated struct Article: Codable, Identifiable, Sendable {
    let id: String
    let title: String
    let summary: String
    let date: String
    let sha256: String

    var day: Date? {
        guard date.utf8.count == 10,
            let day = try? Date(date, strategy: .iso8601.year().month().day().dateSeparator(.dash)),
            day.formatted(.iso8601.year().month().day().dateSeparator(.dash)) == date
        else { return nil }
        return day
    }
}

nonisolated struct ArticleIndex: Codable, Sendable {
    let version: Int
    let posts: [Article]

    static func read(_ data: Data) throws -> Self {
        struct Header: Decodable { let version: Int }
        let decoder = JSONDecoder()
        let header = try decoder.decode(Header.self, from: data)
        guard header.version == 1 else { throw ArticleError.version(header.version) }

        return try decoder.decode(Self.self, from: data).validated()
    }

    func validated() throws -> Self {
        guard version == 1 else { throw ArticleError.version(version) }
        guard posts.count <= 128 else { throw ArticleError.tooLarge }
        var ids = Set<String>()
        for post in posts {
            guard post.id.utf8.count <= 80,
                post.id.wholeMatch(of: /[a-z0-9](?:[a-z0-9-]*[a-z0-9])?/) != nil, ids.insert(post.id).inserted
            else { throw ArticleError.invalidID }
            guard post.day != nil, post.sha256.wholeMatch(of: /[a-f0-9]{64}/) != nil,
                !post.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { throw ArticleError.invalidIndex }
        }
        return self
    }
}

nonisolated enum ArticleError: LocalizedError {
    case source, tooLarge, invalidID, invalidIndex
    case body(String)
    case version(Int)

    var errorDescription: String? {
        switch self {
        case .source: "The article source is unavailable or is not a direct HTTPS address."
        case .tooLarge: "The article source exceeds its size limit."
        case .invalidID: "The index contains an invalid or repeated article ID."
        case .invalidIndex: "The index contains invalid article metadata."
        case .body(let id): "The Markdown for \(id) does not match the index."
        case .version(let version): "The article index format \(version) is unsupported."
        }
    }
}

nonisolated struct ArticleSite: Sendable {
    let base: URL

    init(_ url: URL) throws {
        guard Self.webURL(url), var parts = URLComponents(url: url, resolvingAgainstBaseURL: true),
            parts.query == nil, parts.fragment == nil
        else { throw ArticleError.source }
        if !parts.path.hasSuffix("/") { parts.percentEncodedPath += "/" }
        guard let base = parts.url else { throw ArticleError.source }
        self.base = base
    }

    static func webURL(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host()?.isEmpty == false && url.user() == nil && url.password() == nil
    }

    func contains(_ url: URL) -> Bool {
        Self.webURL(url) && url.host()?.lowercased() == base.host()?.lowercased() && (url.port ?? 443) == (base.port ?? 443)
    }

    var notes: URL { base.appending(component: "notes", directoryHint: .isDirectory) }
    var index: URL { notes.appending(component: "index.json") }
    func page(_ id: String) -> URL { notes.appending(component: id, directoryHint: .isDirectory) }
    func body(_ id: String) -> URL { notes.appending(component: "\(id).md") }
}

nonisolated struct ArticleEdition: Codable, Sendable {
    static let indexLimit = 256 * 1024
    static let bodyLimit = 256 * 1024
    static let imageLimit = 2 * 1024 * 1024
    static let totalLimit = 8 * 1024 * 1024

    let site: URL?
    let index: ArticleIndex
    let bodies: [String: String]
    let images: [URL: Data]

    var ordered: [Article] {
        index.posts.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
    }

    static func assemble(
        site: ArticleSite?,
        index bytes: Data,
        prior: Self? = nil,
        readBody: (String) async throws -> Data,
        readImage: (URL) async throws -> Data
    ) async throws -> Self {
        guard bytes.count <= indexLimit else { throw ArticleError.tooLarge }
        let index = try ArticleIndex.read(bytes)
        let previous = prior?.site == site?.base ? prior : nil
        let hashes = Dictionary(uniqueKeysWithValues: (previous?.index.posts ?? []).map { ($0.id, $0.sha256) })
        var bodies: [String: String] = [:]
        var bodyBytes = 0
        for post in index.posts {
            try Task.checkCancellation()
            let markdown: String
            if hashes[post.id] == post.sha256, let saved = previous?.bodies[post.id] {
                markdown = saved
            } else {
                let data = try await readBody(post.id)
                let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                guard data.count <= bodyLimit, hash == post.sha256,
                    let text = String(validating: data, as: UTF8.self)
                else { throw ArticleError.body(post.id) }
                markdown = text
            }
            bodyBytes += markdown.utf8.count
            guard bodyBytes <= totalLimit else { throw ArticleError.tooLarge }
            bodies[post.id] = markdown
        }
        let images = try await pictures(site: site, posts: index.posts, bodies: bodies, previous: previous, read: readImage)
        return Self(site: site?.base, index: index, bodies: bodies, images: images)
    }

    private static func pictures(
        site: ArticleSite?, posts: [Article], bodies: [String: String], previous: Self?, read: (URL) async throws -> Data
    ) async throws -> [URL: Data] {
        guard let site else { return [:] }
        var pictures: [URL: Data] = [:]
        var seen = Set<URL>()
        var bytes = 0
        let deadline = ContinuousClock.now.advanced(by: .seconds(8))
        for post in posts {
            guard let markdown = bodies[post.id] else { continue }
            for url in ArticleMarkdown.imageURLs(in: markdown, page: site.page(post.id)) where site.contains(url) {
                try Task.checkCancellation()
                guard seen.insert(url).inserted else { continue }
                let data: Data?
                if let saved = previous?.images[url] {
                    data = saved
                } else if ContinuousClock.now < deadline, seen.count <= 128 {
                    data = try? await read(url)
                } else {
                    data = nil
                }
                guard let data, data.count <= imageLimit, bytes + data.count <= totalLimit, ArticleMarkdown.isPicture(data)
                else { continue }
                bytes += data.count
                pictures[url] = data
            }
        }
        return pictures
    }
}

nonisolated final class ArticleRequests: NSObject, URLSessionTaskDelegate, Sendable {
    func session() -> URLSession {
        let settings = URLSessionConfiguration.ephemeral
        settings.httpShouldSetCookies = false
        settings.httpCookieStorage = nil
        settings.urlCredentialStorage = nil
        settings.urlCache = nil
        settings.requestCachePolicy = .reloadIgnoringLocalCacheData
        settings.httpAdditionalHeaders = ["User-Agent": "Articles/1"]
        settings.timeoutIntervalForResource = 12
        return URLSession(configuration: settings, delegate: self, delegateQueue: nil)
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    static func read(_ url: URL, site: ArticleSite, session: URLSession, limit: Int) async throws -> Data {
        guard site.contains(url) else { throw ArticleError.source }
        let (stream, response) = try await session.bytes(from: url)
        guard let response = response as? HTTPURLResponse, response.statusCode == 200,
            let finalURL = response.url, site.contains(finalURL)
        else { throw ArticleError.source }
        guard response.expectedContentLength <= limit else { throw ArticleError.tooLarge }
        var data = Data()
        for try await byte in stream {
            guard data.count < limit else { throw ArticleError.tooLarge }
            data.append(byte)
        }
        return data
    }

    @concurrent
    static func refresh(_ site: ArticleSite, prior: ArticleEdition?) async throws -> ArticleEdition {
        let session = ArticleRequests().session()
        defer { session.invalidateAndCancel() }
        let deadline = ContinuousClock.now.advanced(by: .seconds(30))
        let index = try await read(site.index, site: site, session: session, limit: ArticleEdition.indexLimit)
        return try await ArticleEdition.assemble(site: site, index: index, prior: prior) { id in
            guard ContinuousClock.now < deadline else { throw URLError(.timedOut) }
            return try await read(site.body(id), site: site, session: session, limit: ArticleEdition.bodyLimit)
        } readImage: { url in
            try await read(url, site: site, session: session, limit: ArticleEdition.imageLimit)
        }
    }
}
#endif
