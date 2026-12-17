// Draws the empty list over each recipe to PNG files, with the starter's own material code. `render.py` builds and runs
// it. It opens no window.
//
// It also checks the two things a picture can hide: that the shader drew something, and that no pixel of the message
// changed because a material is behind it.

import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// The starter's `Product`, of which the material code reads one value. Each panel passes its own layers instead.
enum Product {
    static let material: [TextureLayer] = []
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

private struct Panel: View {
    let caption: String
    let layers: [TextureLayer]
    let scheme: ColorScheme
    /// Without the material, for the comparison.
    var isPlain = false

    var body: some View {
        Message()
            .materialBackground(!isPlain, layers: layers)
            .overlay(alignment: .bottom) {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                    .padding(4)
                    .background(page, in: Capsule())
                    .padding(8)
            }
            .frame(width: 260, height: 440)
            .background(page)
            .environment(\.colorScheme, scheme)
    }

    private var page: Color { scheme == .dark ? .black : .white }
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
private func check(_ name: String, _ layers: [TextureLayer], _ scheme: ColorScheme) -> Bool {
    let plain = pixels(of: image(of: Panel(caption: name, layers: layers, scheme: scheme, isPlain: true)))
    let drawn = pixels(of: image(of: Panel(caption: name, layers: layers, scheme: scheme)))
    let page: UInt8 = scheme == .dark ? 0 : 255
    var message = 0
    var changedUnder = 0
    var changedAround = 0
    for start in stride(from: 0, to: plain.count, by: 4) {
        let color = start..<start + 3
        let changed = zip(plain[color], drawn[color]).contains { abs(Int($0) - Int($1)) > 1 }
        if plain[color].contains(where: { abs(Int($0) - Int(page)) > 1 }) {
            message += 1
            if changed { changedUnder += 1 }
        } else if changed {
            changedAround += 1
        }
    }
    let share = Double(changedAround) / Double(plain.count / 4)
    print(
        "\(name) \(scheme == .dark ? "dark" : "light"): \(changedUnder) of \(message) message pixels changed, "
            + "material on \(Int(share * 100))% of the panel")
    return changedUnder == 0 && changedAround > 0
}

private func write(_ view: some View, to path: String) {
    let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image(of: view), nil)
    precondition(CGImageDestinationFinalize(destination), "Could not write \(path)")
}

@main
struct Render {
    static func main() {
        let folder = CommandLine.arguments[1]
        var passed = true
        for (name, recipes) in [("identities", Recipes.identities), ("others", Recipes.others)] {
            // Both appearances for the identities. One row is enough for the rest, and keeps the files small.
            let shown: [ColorScheme] = name == "identities" ? [.light, .dark] : [.light]
            let rows = shown.map { scheme in
                recipes.map { Panel(caption: $0.caption, layers: $0.layers, scheme: scheme) }
            }
            write(Sheet(rows: rows), to: "\(folder)/\(name).png")
            for scheme in [ColorScheme.light, .dark] {
                for recipe in recipes where !check(recipe.caption, recipe.layers, scheme) {
                    passed = false
                }
            }
        }
        exit(passed ? 0 : 1)
    }
}
