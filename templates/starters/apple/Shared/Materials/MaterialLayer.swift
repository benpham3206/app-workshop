/// One layer of a material. A material is a list of layers applied in order, so a new feel is a new list and no new
/// shader. A texture paints ink over what is below it. A finish takes everything below it as a relief, where more ink
/// stands higher, and changes how it is lit or shown. `Product.material` holds the app's list.
enum MaterialLayer {
    /// `strength` is how opaque the ink is where the texture is densest, from 0 to 1.
    case texture(Texture, ink: Ink = .text, strength: Double)
    /// `strength` is how much of the finish shows, from 0 to 1.
    case finish(Finish, strength: Double = 1)

    var isTexture: Bool {
        switch self {
        case .texture: true
        case .finish: false
        }
    }

    /// The textures in `App/Materials.metal`. Lengths are in points, and angles in degrees, clockwise.
    enum Texture {
        /// Specks of random darkness, `size` on a side.
        case grain(size: Double)
        /// Soft patches about `size` across, drawn out `stretch` times as long. A large stretch makes fibers.
        case cloud(size: Double, stretch: Double = 1, angle: Double = 0)
        /// Parallel lines. Two layers at right angles make a grid.
        case lines(spacing: Double, width: Double, angle: Double = 0)
        /// A lattice of round dots. With `wave` above 0, dots in diagonal bands shrink by up to that share.
        case dots(spacing: Double, diameter: Double, angle: Double = 0, wave: Double = 0)
        /// Irregular cells about `size` across, rounded off over `bevel`: tiles, stones, or pebbled leather.
        case cells(size: Double, bevel: Double)
        /// Ridges `size` apart, bent out of line by `bend`, from 0 for straight: sand, silk, or water.
        case waves(size: Double, angle: Double = 0, bend: Double = 0)
    }

    /// The finishes in `App/Materials.metal`. `depth` is how high the relief stands, in points, where the ink is solid.
    enum Finish {
        /// Sunlight from `sun` degrees above the horizon, coming from `angle` degrees clockwise from the top. A low
        /// sun is orange and throws long blue shadows. `gloss` adds a highlight, from 0 to 1.
        case light(sun: Double, angle: Double, depth: Double, gloss: Double = 0)
        /// Holographic foil: a grating of `pitch` grooves to the millimeter, read along `angle`. `materialTilt` turns it.
        case foil(pitch: Double, angle: Double = 0, depth: Double = 0, gloss: Double = 0)
        /// An arcade monitor: a tube curved by `curve`, scanlines `lines` apart, red and blue `fringe` points out of
        /// line, and `glow`. `curve` and `glow` go from 0 to 1.
        case screen(curve: Double, fringe: Double = 0, lines: Double = 4, glow: Double = 0)
    }

    /// The color a texture is drawn in. Both follow Light and Dark Mode.
    enum Ink {
        case text, accent
    }
}
