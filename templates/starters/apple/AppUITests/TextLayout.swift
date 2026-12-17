import CoreGraphics

/// Text that lies over other text, or leaves the screen or the row that holds it. Apple's audit reports clipped text and
/// none of these, so the audit's walk reads them from the snapshot it already takes.
nonisolated enum TextLayout {
    /// One text on screen. `row` is the list row that holds it. `layer` names the bar, alert, or popover it is part of,
    /// and only texts of one layer can cover each other, since a list scrolls under a bar on purpose.
    struct Shown {
        let label: String
        let frame: CGRect
        var row: CGRect?
        var layer = 0
    }

    /// A text's frame is rounded and reaches past its letters, so this many points are not a fault.
    static let slack: CGFloat = 2

    static func faults(in texts: [Shown], screen: CGRect) -> [String] {
        var found: [String] = []
        for (index, text) in texts.enumerated() {
            if text.frame.minX < screen.minX - slack || text.frame.maxX > screen.maxX + slack {
                found.append("'\(text.label)' leaves the side of the screen")
            }
            if let row = text.row, !row.insetBy(dx: -slack, dy: -slack).contains(text.frame) {
                found.append("'\(text.label)' leaves the row that holds it")
            }
            for other in texts[(index + 1)...] where other.layer == text.layer {
                let both = text.frame.intersection(other.frame)
                guard !both.isNull, both.width > slack, both.height > slack else { continue }
                // An element that joins its children's words is listed around each child.
                if text.label.contains(other.label), text.frame.contains(other.frame) { continue }
                if other.label.contains(text.label), other.frame.contains(text.frame) { continue }
                found.append("'\(text.label)' and '\(other.label)' overlap by \(Int(both.width)) by \(Int(both.height)) points")
            }
        }
        return found
    }
}

#if os(iOS)
import XCTest

extension TextLayout {
    /// The texts of a snapshot that are on the screen, each with its row and its layer.
    @MainActor static func texts(in snapshot: any XCUIElementSnapshot) -> [Shown] {
        var found: [Shown] = []
        var layers = 0
        @MainActor func walk(_ element: any XCUIElementSnapshot, row: CGRect?, layer: Int) {
            var row = row
            var layer = layer
            switch element.elementType {
            case .cell:
                row = element.frame
            case .navigationBar, .tabBar, .toolbar, .alert, .sheet, .popover, .keyboard:
                layers += 1
                layer = layers
                row = nil
            case .staticText where !element.label.isEmpty && element.frame.intersects(snapshot.frame):
                found.append(Shown(label: element.label, frame: element.frame, row: row, layer: layer))
            default:
                break
            }
            for child in element.children { walk(child, row: row, layer: layer) }
        }
        walk(snapshot, row: nil, layer: 0)
        return found
    }
}
#endif
