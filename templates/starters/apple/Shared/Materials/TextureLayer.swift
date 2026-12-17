/// One texture of a material, with only the knobs that texture reads. A material is a list of layers, drawn one over
/// another, so a new feel is a new list and no new shader. `Product.material` holds the app's list.
struct TextureLayer {
    /// The textures in `App/Textures.metal`. Lengths are in points, and angles in degrees, clockwise.
    enum Texture {
        /// Specks of random darkness, `size` on a side.
        case grain(size: Double)
        /// Soft patches about `size` across, drawn out `stretch` times as long. A large stretch makes fibers.
        case cloud(size: Double, stretch: Double = 1, angle: Double = 0)
        /// Parallel lines. Two layers at right angles make a grid.
        case lines(spacing: Double, width: Double, angle: Double = 0)
        /// A lattice of round dots. With `wave` above 0, dots in diagonal bands shrink by up to that share.
        case dots(spacing: Double, diameter: Double, angle: Double = 0, wave: Double = 0)
    }

    /// The color a texture is drawn in. Both follow Light and Dark Mode.
    enum Ink {
        case text, accent
    }

    let texture: Texture
    var ink = Ink.text
    /// How opaque the ink is where the texture is densest, from 0 to 1.
    let strength: Double
}
