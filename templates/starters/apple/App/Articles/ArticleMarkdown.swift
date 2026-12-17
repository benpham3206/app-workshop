#if MODULE_ARTICLES
import Foundation
import ImageIO
import UniformTypeIdentifiers

nonisolated enum ArticleMarkdown {
    struct Block: Identifiable {
        let id: Int
        var level: Int?
        var code = false
        var quote = false
        var indent = 0
        var marker: String?
        var parts: [Part] = []
    }

    enum Part {
        case text(AttributedString)
        case picture(URL, alt: String)
    }

    private static func parsed(_ markdown: String, page: URL?) -> AttributedString {
        (try? AttributedString(markdown: markdown, options: .init(interpretedSyntax: .full), baseURL: page)) ?? ""
    }

    static func imageURLs(in markdown: String, page: URL) -> [URL] {
        parsed(markdown, page: page).runs.compactMap { $0.imageURL?.absoluteURL }
    }

    static func blocks(in markdown: String, page: URL?) -> [Block] {
        let text = parsed(markdown, page: page)
        var blocks: [Block] = []
        var seenItems = Set<Int>()
        for run in text.runs {
            let inline = run.inlinePresentationIntent ?? []
            if inline.contains(.inlineHTML) || inline.contains(.blockHTML) { continue }
            let components = run.presentationIntent?.components ?? []
            let id = components.first?.identity ?? 0
            if blocks.last?.id != id {
                var block = Block(id: id)
                var item: (identity: Int, ordinal: Int)?
                for component in components {
                    switch component.kind {
                    case .header(let level): block.level = level
                    case .codeBlock: block.code = true
                    case .blockQuote: block.quote = true
                    case .listItem(let ordinal):
                        block.indent += 1
                        if item == nil { item = (component.identity, ordinal) }
                    case .orderedList, .unorderedList:
                        if let found = item {
                            if seenItems.insert(found.identity).inserted {
                                if case .orderedList = component.kind {
                                    block.marker = "\(found.ordinal)."
                                } else {
                                    block.marker = "•"
                                }
                            }
                            item = nil
                        }
                    default: break
                    }
                }
                blocks.append(block)
            }
            let index = blocks.count - 1
            if let url = run.imageURL {
                blocks[index].parts.append(.picture(url.absoluteURL, alt: String(text[run.range].characters)))
            } else {
                var part = inline.contains(.lineBreak) ? AttributedString("\n") : AttributedString(text[run.range])
                if let link = part.link, !ArticleSite.webURL(link.absoluteURL) { part.link = nil }
                if case .text(var previous) = blocks[index].parts.last {
                    previous.append(part)
                    blocks[index].parts[blocks[index].parts.count - 1] = .text(previous)
                } else {
                    blocks[index].parts.append(.text(part))
                }
            }
        }
        return blocks
    }

    private static func pictureSource(_ data: Data) -> CGImageSource? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options),
            let type = CGImageSourceGetType(source) as String?,
            [UTType.jpeg, .png, .gif, .webP, .heic].contains(where: { $0.identifier == type })
        else { return nil }
        return source
    }

    static func isPicture(_ data: Data) -> Bool {
        pictureSource(data) != nil
    }

    static func thumbnail(_ data: Data) -> CGImage? {
        guard let source = pictureSource(data) else { return nil }
        let options =
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600,
            ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }
}
#endif
