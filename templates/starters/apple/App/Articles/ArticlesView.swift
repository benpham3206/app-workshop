#if MODULE_ARTICLES
import SwiftUI
import os

@Observable
final class ArticleLibrary {
    static let shared = ArticleLibrary()

    private(set) var edition: ArticleEdition?
    private(set) var readIDs: Set<String> = []
    private var phase = ArticlesPhase.idle
    private var refreshID = UUID()
    private var seed: ArticleEdition?
    private var logger: Logger { Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "articles") }

    func open() async {
        guard send(.refresh) else { return }
        let id = refreshID
        defer {
            if id == refreshID { send(.settled) }
        }

        let directory = Storage.standard.url(Store.articles.folder!)
        let seedURL = Bundle.main.url(forResource: "ArticleSeed", withExtension: "json")
        let stored = await Self.load(seed: seedURL, directory: directory)
        guard id == refreshID, !Task.isCancelled else { return }
        seed = stored.seed
        edition = stored.edition
        readIDs.formUnion(stored.reads)

        guard let source = seed?.site, let site = try? ArticleSite(source) else { return }
        do {
            let updated = try await ArticleRequests.refresh(site, prior: edition)
            let bytes = try await Self.encode(updated)
            guard id == refreshID, !Task.isCancelled else { return }
            let file = directory.appending(component: "edition.json")
            try Self.prepare(directory)
            try bytes.write(to: file, options: [.atomic])
            edition = updated
        } catch {
            logger.debug("Article refresh kept the last saved edition. \(error.localizedDescription, privacy: .private)")
        }
    }

    private struct Saved: Sendable {
        let seed: ArticleEdition?
        let edition: ArticleEdition?
        let reads: Set<String>
    }

    @concurrent
    private static func load(seed: URL?, directory: URL) async -> Saved {
        let decoder = JSONDecoder()
        let bundled = seed.flatMap { try? decoder.decode(ArticleEdition.self, from: Data(contentsOf: $0)) }
        let file = directory.appending(component: "edition.json")
        let decoded = try? decoder.decode(ArticleEdition.self, from: Data(contentsOf: file))
        let downloaded = decoded.flatMap { value in
            guard value.site == bundled?.site, (try? value.index.validated()) != nil,
                value.index.posts.allSatisfy({ value.bodies[$0.id] != nil })
            else { return nil as ArticleEdition? }
            return value
        }
        return Saved(seed: bundled, edition: downloaded ?? bundled, reads: ArticleReadFile.read(directory))
    }

    @concurrent
    private static func encode(_ edition: ArticleEdition) async throws -> Data {
        try JSONEncoder().encode(edition)
    }

    private static func prepare(_ directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var copy = directory
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try copy.setResourceValues(attributes)
    }

    func markRead(_ id: String) {
        let directory = Storage.standard.url(Store.articles.folder!)
        do {
            let saved = try ArticleReadFile.record(id, directory: directory, prepare: Self.prepare)
            readIDs.formUnion(saved)
        } catch {
            logger.error("Article reading history could not be saved. \(error.localizedDescription, privacy: .private)")
        }
    }

    func forget() {
        refreshID = UUID()
        send(.settled)
        edition = seed
        readIDs = []
    }

    @discardableResult
    private func send(_ event: ArticlesEvent) -> Bool {
        guard let next = phase.next(event) else { return false }
        phase = next
        return true
    }
}

private nonisolated struct ArticleReadFile: Codable {
    let version: Int
    let read: Set<String>

    private static func load(_ directory: URL) throws -> Self {
        do {
            return try JSONDecoder().decode(Self.self, from: Data(contentsOf: directory.appending(component: Store.articleReadFile)))
        } catch CocoaError.fileReadNoSuchFile {
            return Self(version: Store.articles.version, read: [])
        }
    }

    static func read(_ directory: URL) -> Set<String> {
        (try? load(directory))?.read ?? []
    }

    static func record(_ id: String, directory: URL, prepare: (URL) throws -> Void) throws -> Set<String> {
        let saved = try load(directory)
        guard saved.version == Store.articles.version else { throw ArticleError.version(saved.version) }
        if saved.read.contains(id) { return saved.read }
        let read = saved.read.union([id])
        try prepare(directory)
        let bytes = try JSONEncoder().encode(Self(version: saved.version, read: read))
        let protection = Store.articles.protection?.writingOptions ?? []
        try bytes.write(to: directory.appending(component: Store.articleReadFile), options: protection.union(.atomic))
        return read
    }
}

struct ArticlesEntry: View {
    #if os(macOS)
    @State private var showsArticles = false
    #endif

    var body: some View {
        #if os(macOS)
        Button {
            showsArticles = true
        } label: {
            Label("Articles", systemImage: "book")
        }
        .sheet(isPresented: $showsArticles) {
            NavigationStack {
                ArticlesList()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { showsArticles = false }
                        }
                    }
            }
            .frame(minWidth: 440, minHeight: 480)
        }
        #else
        NavigationLink {
            ArticlesList()
        } label: {
            Label("Articles", systemImage: "book")
        }
        #endif
    }
}

#if os(iOS)
/// The articles in a sheet of their own, which the side menu opens on iPhone.
struct ArticlesSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ArticlesList()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .close) { dismiss() }
                    }
                }
        }
    }
}
#endif

private struct ArticlesList: View {
    private var library: ArticleLibrary { .shared }

    var body: some View {
        List {
            if let edition = library.edition, !edition.index.posts.isEmpty {
                ForEach(edition.ordered) { post in
                    if let markdown = edition.bodies[post.id] {
                        NavigationLink {
                            ArticleReader(post: post, markdown: markdown, edition: edition)
                        } label: {
                            VStack(alignment: .leading, spacing: Theme.gap(6)) {
                                Text(verbatim: post.title).themeFont(.headline)
                                Text(verbatim: post.summary).themeFont(.subheadline).foregroundStyle(.secondary)
                                HStack {
                                    if let day = post.day {
                                        Text(day.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, timeZone: .gmt)))
                                    }
                                    if !library.readIDs.contains(post.id) {
                                        Text("Unread")
                                            .foregroundStyle(.primary)
                                    }
                                }
                                .themeFont(.caption)
                                .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, Theme.gap(4))
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            } else {
                ContentUnavailableView("No articles are available.", systemImage: "book")
            }
        }
        .navigationTitle("Articles")
        .task { await library.open() }
        .refreshable { await library.open() }
    }
}

private struct ArticleReader: View {
    let post: Article
    let markdown: String
    let edition: ArticleEdition
    @State private var blocks: [ArticleMarkdown.Block] = []
    @State private var pictures: [URL: CGImage] = [:]

    private var page: URL? { edition.site.flatMap { try? ArticleSite($0).page(post.id) } }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.gap(16)) {
                Text(verbatim: post.title)
                    .themeFont(.largeTitle, weight: .bold)
                    .accessibilityHeading(.h1)
                ForEach(blocks) { block in
                    HStack(alignment: .firstTextBaseline, spacing: Theme.gap(8)) {
                        if let marker = block.marker {
                            Text(verbatim: marker)
                        }
                        VStack(alignment: .leading, spacing: Theme.gap(8)) {
                            ForEach(block.parts.indices, id: \.self) { index in
                                switch block.parts[index] {
                                case .text(let text):
                                    words(text, block: block)
                                case .picture(let url, let alt):
                                    if let picture = pictures[url] {
                                        Image(decorative: picture, scale: 1)
                                            .resizable()
                                            .scaledToFit()
                                            .accessibilityLabel(Text(verbatim: alt))
                                            .accessibilityHidden(alt.isEmpty)
                                    } else if !alt.isEmpty {
                                        Text(verbatim: alt)
                                            .themeFont(.callout)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.leading, CGFloat(min(block.indent, 3) * 12))
                    .padding(.leading, block.quote ? 12 : 0)
                    .background(alignment: .leading) {
                        if block.quote {
                            Rectangle().fill(.secondary).frame(width: 2).accessibilityHidden(true)
                        }
                    }
                }
                if let page {
                    ShareLink(item: page) { Label("Share Article", systemImage: "square.and.arrow.up") }
                        .themeSecondaryButton()
                }
            }
            .frame(maxWidth: 650, alignment: .leading)
            .padding(Theme.gap(20))
            .frame(maxWidth: .infinity)
            .textSelection(.enabled)
        }
        .navigationTitle(Text(verbatim: post.title))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .environment(\.openURL, OpenURLAction { url in ArticleSite.webURL(url) ? .systemAction : .discarded })
        .task(id: post.id) {
            ArticleLibrary.shared.markRead(post.id)
            let article = await Self.prepare(markdown, page: page, images: edition.images)
            guard !Task.isCancelled else { return }
            blocks = article.blocks
            pictures = article.pictures
        }
    }

    @concurrent
    private static func prepare(
        _ markdown: String, page: URL?, images: [URL: Data]
    ) async -> (blocks: [ArticleMarkdown.Block], pictures: [URL: CGImage]) {
        let blocks = ArticleMarkdown.blocks(in: markdown, page: page)
        var pictures: [URL: CGImage] = [:]
        var pixels = 0
        for block in blocks {
            for part in block.parts {
                guard !Task.isCancelled, pixels < 8_000_000,
                    case .picture(let url, _) = part, pictures[url] == nil,
                    let bytes = images[url], let picture = ArticleMarkdown.thumbnail(bytes)
                else { continue }
                let count = picture.width * picture.height
                if pixels + count <= 8_000_000 {
                    pixels += count
                    pictures[url] = picture
                }
            }
        }
        return (blocks, pictures)
    }

    @ViewBuilder
    private func words(_ text: AttributedString, block: ArticleMarkdown.Block) -> some View {
        let view = Text(text)
        if let level = block.level {
            view.themeFont(level <= 2 ? .title2 : .headline, weight: level <= 2 ? .bold : .semibold).accessibilityHeading(heading(level))
        } else if block.code {
            view.themeCodeFont()
        } else {
            view.themeFont(.body)
        }
    }

    private func heading(_ level: Int) -> AccessibilityHeadingLevel {
        switch level {
        case 1: .h1
        case 2: .h2
        case 3: .h3
        case 4: .h4
        case 5: .h5
        default: .h6
        }
    }
}
#endif
