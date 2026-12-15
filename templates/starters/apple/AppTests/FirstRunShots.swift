#if canImport(UIKit) && !os(watchOS)
import SwiftUI
import Testing
import UIKit

@testable import {{TEST_HOST_NAME}}

/// Draws each question of the first run in light, in dark, and at the largest text size, into
/// `docs/quality/evidence/first-run`, and checks that each title can be read at that size.
@MainActor
struct FirstRunShots {
    struct Look {
        let name: String
        var style = UIUserInterfaceStyle.light
        var size = UIContentSizeCategory.large
    }

    static let looks = [Look(name: "light"), Look(name: "dark", style: .dark), Look(name: "largest", size: .accessibilityExtraExtraExtraLarge)]

    private func scene() throws -> UIWindowScene {
        try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
    }

    // A simulator writes into this folder on the Mac. A device cannot reach it.
    #if targetEnvironment(simulator)
    @Test func drawEachQuestion() async throws {
        let scene = try scene()
        let folder = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "docs/quality/evidence/first-run")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        for (index, question) in FirstRunQuestion.all.enumerated() {
            for look in Self.looks {
                let previous = scene.keyWindow
                let window = UIWindow(windowScene: scene)
                defer {
                    window.isHidden = true
                    previous?.makeKey()
                }
                window.rootViewController = UIHostingController(rootView: FirstRunView(firstRun: opened(at: index)).appTypography())
                window.traitOverrides.userInterfaceStyle = look.style
                window.traitOverrides.preferredContentSizeCategory = look.size
                window.makeKeyAndVisible()
                try await Task.sleep(for: .seconds(1))
                let name = "\(index + 1)-\(question.id)-\(look.name)"
                try save(window, to: folder.appending(path: "\(name).png"))
                // At the largest size a screen scrolls. This picture shows that its last part clears the button.
                if look.size.isAccessibilityCategory, let scroll = form(in: window.rootViewController?.view) {
                    let end = scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height
                    if end > -scroll.adjustedContentInset.top {
                        scroll.setContentOffset(CGPoint(x: 0, y: end), animated: false)
                        try await Task.sleep(for: .seconds(1))
                        try save(window, to: folder.appending(path: "\(name)-end.png"))
                    }
                }
            }
        }
    }

    private func save(_ window: UIWindow, to file: URL) throws {
        var complete = false
        let picture = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            complete = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try #require(complete, "The view hierarchy did not draw a complete screenshot.")
        try #require(picture.pngData()).write(to: file)
    }

    /// The form on screen. The navigation stack takes the screens behind it out of the window.
    private func form(in view: UIView?) -> UIScrollView? {
        var waiting = view.map { [$0] } ?? []
        while let next = waiting.popLast() {
            if let form = next as? UICollectionView, form.window != nil { return form }
            waiting.append(contentsOf: next.subviews)
        }
        return nil
    }
    #endif

    /// The first run on question `index`, with the questions before it answered.
    private func opened(at index: Int) -> FirstRun {
        let questions = FirstRunQuestion.all
        let answers = questions.prefix(index).map { question -> (String, FirstRunAnswer) in
            let answer: FirstRunAnswer =
                switch question.kind {
                case .choice(let choices): .choice(choices[0].id)
                case .date: .day(FirstRunDay(.now))
                case .birthDate: .day(FirstRunDay(year: 1990, month: 5, day: 17))
                case .text: .text("Sample")
                case .age: .ageNotShared
                }
            return (question.id, answer)
        }
        let store = FirstRunStore(file: URL.temporaryDirectory.appending(path: "first-run-shots-\(UUID().uuidString).json"))
        store.save(.init(answers: Dictionary(uniqueKeysWithValues: answers), current: questions[index].id))
        return FirstRun(store: store)
    }

    /// The floor: at the largest text size, no word of a title is wider than the screen, and the whole
    /// title fits between the navigation bar and the button.
    @Test func everyTitleReadsAtTheLargestTextSize() throws {
        let window = try #require(try scene().keyWindow)
        let safe = window.safeAreaLayoutGuide.layoutFrame
        let width = safe.width - 64  // The form's margins and the row's insets, 16 pt on each side.
        let button = size(
            of: Button {
            } label: {
                Text("Next").frame(maxWidth: .infinity)
            }.controlSize(.large), width: width)
        let room = safe.height - 56 - button.height - 32  // The navigation bar, the button, and its padding.

        for question in FirstRunQuestion.all {
            for word in String(localized: question.title).split(separator: " ") {
                let needed = size(of: FirstRunTitle(title: "\(String(word))").fixedSize(), width: 10_000).width
                #expect(needed <= width, "\(question.id): “\(word)” is \(Int(needed)) pt wide and the screen leaves \(Int(width)) pt")
            }
            let needed = size(of: FirstRunTitle(title: question.title).fixedSize(horizontal: false, vertical: true), width: width).height
            #expect(needed <= room, "\(question.id): the title is \(Int(needed)) pt tall and the screen leaves \(Int(room)) pt")
        }
    }

    private func size(of view: some View, width: CGFloat) -> CGSize {
        let host = UIHostingController(rootView: view.appTypography().dynamicTypeSize(.accessibility5))
        return host.sizeThatFits(in: CGSize(width: width, height: 10_000))
    }
}
#endif
