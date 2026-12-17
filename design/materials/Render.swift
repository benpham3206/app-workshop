// Draws the empty list over each recipe to PNG files, with the starter's own material code. `render.py` builds and runs
// it. It opens no window.
//
// It also checks what a picture can hide: that the shaders drew something, that no pixel of the message changed
// because a material is behind it, and that a showpiece's two settings really differ.

import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// The starter's `Product`, of which the material code reads one value. Each panel passes its own layers instead.
enum Product {
    static let material: [MaterialLayer] = []
}

/// The starter's empty list message. The button is drawn here because `ImageRenderer` cannot draw a system button.
private struct Message: View {
    var body: some View {
        ContentUnavailableView {
            Label {
                Text("No Results Yet").clearsMaterial()
            } icon: {
                Image(systemName: "tray").clearsMaterial()
            }
        } description: {
            Text("Start the first task to see its result here.").clearsMaterial()
        } actions: {
            Text("Start")
                .font(.headline)
                .foregroundStyle(.white)
                .padding(.horizontal, 28)
                .padding(.vertical, 10)
                .background(Color.accentColor, in: Capsule())
                .clearsMaterial()
        }
    }
}

/// One picture of the empty list: a material, how far it is tipped, and the appearance.
struct Shot {
    let caption: String
    let layers: [MaterialLayer]
    var tilt = CGSize.zero
    var scheme = ColorScheme.light
}

private struct Panel: View {
    let shot: Shot
    /// Without the material, for the comparison.
    var isPlain = false

    var body: some View {
        Message()
            .materialBackground(!isPlain, layers: shot.layers)
            .overlay(alignment: .bottom) {
                Text(shot.caption)
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                    .padding(4)
                    .background(page, in: Capsule())
                    .padding(8)
            }
            .frame(width: 240, height: 400)
            .background(page)
            .environment(\.colorScheme, shot.scheme)
            .environment(\.materialTilt, shot.tilt)
    }

    private var page: Color { shot.scheme == .dark ? .black : .white }
}

private struct Sheet: View {
    let rows: [[Panel]]

    var body: some View {
        Grid(horizontalSpacing: 4, verticalSpacing: 4) {
            ForEach(rows.indices, id: \.self) { row in
                GridRow {
                    ForEach(rows[row].indices, id: \.self) { rows[row][$0] }
                }
            }
        }
        .background(Color(white: 0.5))
    }
}

private func image(of view: some View) -> CGImage {
    let renderer = ImageRenderer(content: view)
    renderer.scale = 1
    return renderer.cgImage!
}

/// The pixels as red, green, blue, and alpha, one byte each.
private func pixels(of image: CGImage) -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
    bytes.withUnsafeMutableBytes { buffer in
        let context = CGContext(
            data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
    return bytes
}

/// Compares a panel with its plain self. A pixel of the plain one that is not the page's color belongs to the message.
private func check(_ shot: Shot) -> Bool {
    let plain = pixels(of: image(of: Panel(shot: shot, isPlain: true)))
    let drawn = pixels(of: image(of: Panel(shot: shot)))
    let page: UInt8 = shot.scheme == .dark ? 0 : 255
    var message = 0
    var changedUnder = 0
    var changedAround = 0
    var farthest = 0
    for start in stride(from: 0, to: plain.count, by: 4) {
        let color = start..<start + 3
        let changed = zip(plain[color], drawn[color]).contains { abs(Int($0) - Int($1)) > 1 }
        if plain[color].contains(where: { abs(Int($0) - Int(page)) > 1 }) {
            message += 1
            if changed { changedUnder += 1 }
        } else if changed {
            changedAround += 1
            farthest = max(farthest, drawn[color].map { abs(Int($0) - Int(page)) }.max()!)
        }
    }
    let share = Double(changedAround) / Double(plain.count / 4)
    print(
        "\(shot.caption) \(shot.scheme == .dark ? "dark" : "light"): \(changedUnder) of \(message) message pixels changed, "
            + "material on \(Int(share * 100))% of the panel")
    // A finish lights or colors the whole surface, so on a dark page something in it is bright. A finish that a
    // texture's opacity has faded stays near black: it reached 25 of 255 when that happened, against 80 asked here.
    if shot.scheme == .dark, !shot.layers.allSatisfy(\.isTexture), farthest < 80 {
        print("\(shot.caption): the finish is faded, its brightest pixel is \(farthest) from the page")
        return false
    }
    return changedUnder == 0 && changedAround > 0
}

/// Whether the two settings of a showpiece differ on more than one pixel in a hundred.
private func differ(_ first: Shot, _ second: Shot) -> Bool {
    let one = pixels(of: image(of: Panel(shot: first)))
    let other = pixels(of: image(of: Panel(shot: second)))
    var changed = 0
    for start in stride(from: 0, to: one.count, by: 4)
    where zip(one[start..<start + 3], other[start..<start + 3]).contains(where: { abs(Int($0) - Int($1)) > 4 }) {
        changed += 1
    }
    let share = Double(changed) / Double(one.count / 4)
    print("\(first.caption) against \(second.caption): \(Int(share * 100))% of pixels differ")
    return share > 0.01
}

/// Writes a PNG or, for a path ending in `jpg`, a JPEG, which keeps the grain of a lit material small.
private func write(_ view: some View, to path: String) {
    let url = URL(fileURLWithPath: path)
    let type = url.pathExtension == "jpg" ? UTType.jpeg : UTType.png
    let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image(of: view), [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
    precondition(CGImageDestinationFinalize(destination), "Could not write \(path)")
}

@main
struct Render {
    static func main() {
        let folder = CommandLine.arguments[1]
        var passed = true
        for (name, recipes) in [("identities", Recipes.identities), ("others", Recipes.others)] {
            // Both appearances for the identities. One is enough for the rest, and keeps the files small.
            let shown: [ColorScheme] = name == "identities" ? [.light, .dark] : [.light]
            let shots = shown.map { scheme in recipes.map { Shot(caption: $0.caption, layers: $0.layers, scheme: scheme) } }
            // Four to a row, so that a long list stays readable.
            let rows = shots.flatMap { row in
                stride(from: 0, to: row.count, by: 4).map { row[$0..<min($0 + 4, row.count)].map { Panel(shot: $0) } }
            }
            write(Sheet(rows: rows), to: "\(folder)/\(name).\(name == "identities" ? "png" : "jpg")")
            for recipe in recipes {
                for scheme in [ColorScheme.light, .dark] where !check(Shot(caption: recipe.caption, layers: recipe.layers, scheme: scheme)) {
                    passed = false
                }
            }
        }
        let pairs = Recipes.showpieces
        write(Sheet(rows: [pairs.map { Panel(shot: $0.0) }, pairs.map { Panel(shot: $0.1) }]), to: "\(folder)/finishes.jpg")
        for (first, second) in pairs {
            if !differ(first, second) { passed = false }
            if !check(first) || !check(second) { passed = false }
        }
        exit(passed ? 0 : 1)
    }
}
