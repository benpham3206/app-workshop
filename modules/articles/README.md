# Articles

Choose `articles` in `product.json` for an iPhone, iPad, or Mac app that publishes articles on its own site. The module asks for no permissions and adds no entitlement. The starter opens Articles from Settings. Move `ArticlesEntry` to another entry point if that suits your app.

## Bundle a copy

Write each post in the site's `src/content/notes/` folder with its existing title, summary, and date. Build and deploy the site, then run `make articles FROM=https://example.com` in the generated app. To seed from disk, set `FROM` to the built site folder or its `notes` folder. For a local copy the command uses `links.site` from the app's `product.json`. Set `SITE=https://example.com` to supply that address for this import. Include the published address so that refresh, relative links, and Share work. A local copy without a published address still opens offline. The command writes `App/Articles/ArticleSeed.json`, which Xcode bundles. Commit that file with the app. A failed import leaves the last bundle intact.

## Feed format

The site serves `notes/index.json` and `notes/<id>.md` below its base URL. The index has this shape.

```json
{
  "version": 1,
  "posts": [
    {
      "id": "first-post",
      "title": "First post",
      "summary": "This is the first post.",
      "date": "2026-12-16",
      "sha256": "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
    }
  ]
}
```

Each ID is unique, uses lowercase ASCII letters, digits, and hyphens, starts and ends with a letter or digit, and fits in 80 bytes. Dates use valid Gregorian calendar days in `YYYY-MM-DD`. The hash uses lowercase hexadecimal and covers the exact UTF-8 Markdown body bytes, without the front matter. A page's share address is `notes/<id>/`. The app accepts up to 128 posts, a 256 KiB index, a 256 KiB body, and 8 MiB of Markdown in an edition.

## Reading and recovery

The list starts from the newest complete edition saved on this device or the bundle if no edition has been saved. Opening the list refreshes it in the foreground. A refresh reuses the saved bodies whose hashes still match. Only a complete and validated edition replaces the last good one, so posts removed from a valid index disappear together with that update. If the host is unreachable, responds incorrectly, or supplies an unknown format, the last good copy stays available. The module performs no polling or background work.

Foundation parses Markdown. SwiftUI shows headings, paragraphs, list items, quotes, code, pictures, and links, with system text styles, heading levels for VoiceOver, and a capped reading width. HTML and embedded scripts are omitted. Links use HTTPS and open through the system. Use public, direct HTTPS image URLs on the site's own origin, with descriptions. The list refresh fetches pictures independently of what a reader opens. A missing or refused picture keeps its description. Pictures are optional and bounded by 2 MiB per file, 8 MiB for a saved edition, and a 1600 pixel thumbnail dimension. Prefer a new image URL when its pixels change.

Apple's [SwiftUI Text documentation](https://developer.apple.com/documentation/swiftui/text/init%28_%3A%29) and [Foundation Markdown documentation](https://developer.apple.com/documentation/foundation/instantiating-attributed-strings-with-markdown-syntax) were read on 2026-12-16. SwiftUI draws inline styles and links. Foundation provides the block and image attributes the reader uses. The installed iOS 27.3 SDK declares these APIs for the starter's supported releases. Apple's [iOS 26 release notes](https://developer.apple.com/documentation/ios-ipados-release-notes/ios-ipados-26-release-notes) were checked on the same day. The iOS 26 SDK was unavailable locally.

## Privacy

The host can see the network address, time, and requested paths for the index, changed Markdown, and eligible pictures. The requests carry no cookies, account credentials, or per installation identifier. Opening an article does not make a network request. Following a link or sharing a URL uses the system. Reading history stays local, is excluded from backup, is included in Export Your Data, and is cleared by Erase Everything. Erase also clears the downloaded edition. The shipped bundle stays available.

Review the retention and use of logs by your host and CDN when answering [App Store privacy details](https://developer.apple.com/app-store/app-privacy-details/), checked on 2026-12-16. Apple defines collection in terms of access beyond what is needed to service the request in real time. Declare any applicable retained data and its purposes. Adding the module alone adds no collected data entries to the privacy manifest.

## Check before shipping

Verify offline first launch, a changed and a removed article, and recovery after a bad refresh. Try headings with VoiceOver, every control at the largest Dynamic Type size on iPhone, and the reading column in light and dark on iPad and Mac. Translate the reader controls through the string catalog. Titles, summaries, and bodies are editorial content from the feed.
