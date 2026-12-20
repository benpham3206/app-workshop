#if MODULE_ARTICLES
import Foundation

@main
struct ArticleSeed {
    static func main() async {
        do {
            let environment = ProcessInfo.processInfo.environment
            guard let from = environment["FROM"], !from.isEmpty else { throw ArticleError.source }
            let edition = try await load(from, siteOverride: environment["SITE"])
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            let destination = URL(filePath: "App/Articles/ArticleSeed.json")
            try encoder.encode(edition).write(to: destination, options: .atomic)
            print("Bundled \(edition.index.posts.count) articles.")
        } catch {
            FileHandle.standardError.write(Data("Articles: \(error.localizedDescription)\n".utf8))
            Foundation.exit(1)
        }
    }

    private struct Product: Decodable {
        struct Links: Decodable { let site: URL? }
        let links: Links?
    }

    private static func load(_ from: String, siteOverride: String?) async throws -> ArticleEdition {
        if let url = URL(string: from), url.scheme != nil, from.contains("://") {
            return try await ArticleRequests.refresh(ArticleSite(url), prior: nil)
        }
        let product = try JSONDecoder().decode(Product.self, from: Data(contentsOf: URL(filePath: "product.json")))
        let site: ArticleSite?
        if let override = siteOverride, !override.isEmpty {
            guard let url = URL(string: override) else { throw ArticleError.source }
            site = try ArticleSite(url)
        } else {
            site = try product.links?.site.map(ArticleSite.init)
        }

        let input = URL(filePath: from, directoryHint: .isDirectory).standardizedFileURL
        let isNotes = FileManager.default.fileExists(atPath: input.appending(component: "index.json").path)
        let notes = isNotes ? input : input.appending(component: "notes", directoryHint: .isDirectory)
        let root = (isNotes ? input.deletingLastPathComponent() : input).resolvingSymlinksInPath()
        let index = try read(notes.appending(component: "index.json"), inside: root, limit: ArticleEdition.indexLimit)
        return try await ArticleEdition.assemble(site: site, index: index) { id in
            try read(notes.appending(component: "\(id).md"), inside: root, limit: ArticleEdition.bodyLimit)
        } readImage: { url in
            guard let base = site?.base.path(percentEncoded: false), !url.pathExtension.isEmpty else { throw ArticleError.source }
            let directory = base.hasSuffix("/") ? base : base + "/"
            let path = url.path(percentEncoded: false)
            guard path.hasPrefix(directory) else { throw ArticleError.source }
            let file = root.appending(path: String(path.dropFirst(directory.count)))
            return try read(file, inside: root, limit: ArticleEdition.imageLimit)
        }
    }

    private static func read(_ file: URL, inside root: URL, limit: Int) throws -> Data {
        let resolved = file.resolvingSymlinksInPath().standardizedFileURL
        guard resolved.pathComponents.starts(with: root.pathComponents),
            try resolved.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        else { throw ArticleError.source }
        let handle = try FileHandle(forReadingFrom: resolved)
        defer { try? handle.close() }
        let bytes = try handle.read(upToCount: limit + 1) ?? Data()
        guard bytes.count <= limit else { throw ArticleError.tooLarge }
        return bytes
    }
}
#endif
