// The four textures a material is made of, each a SwiftUI color effect with only the knobs it reads. A shader takes
// the ink color and returns it thinned to how much of the ink this point gets, from none to all of it. Positions are
// in points. None takes a time, so a material stays still. `Shared/Materials/TextureLayer.swift` names each knob.

#include <metal_stdlib>
using namespace metal;

/// A number from 0 to 1 that is fixed for each point of the lattice, so a texture is the same on every draw.
static float randomAt(float2 cell) {
    float3 p = fract(float3(cell.xyx) * 0.1031);
    p += dot(p, p.yzx + 33.33);
    return fract((p.x + p.y) * p.z);
}

/// The position in a frame turned `degrees` clockwise.
static float2 turned(float2 position, float degrees) {
    float radians = degrees * M_PI_F / 180.0;
    float c = cos(radians);
    float s = sin(radians);
    return float2(position.x * c + position.y * s, position.y * c - position.x * s);
}

/// Random values blended smoothly between the points of the lattice.
static float smoothRandom(float2 p) {
    float2 cell = floor(p);
    float2 f = smoothstep(0.0, 1.0, fract(p));
    return mix(mix(randomAt(cell), randomAt(cell + float2(1, 0)), f.x),
               mix(randomAt(cell + float2(0, 1)), randomAt(cell + float2(1, 1)), f.x), f.y);
}

/// The share of a pixel inside an edge that is `distance` points past it, smoothed over about one point.
static float inside(float distance) {
    return saturate(0.5 - distance * 2.0);
}

[[ stitchable ]] half4 grainTexture(float2 position, half4 ink, float size) {
    float speck = randomAt(floor(position / size));
    // Squared, so most specks are faint and a few are dark, as in paper.
    return ink * half(speck * speck);
}

[[ stitchable ]] half4 cloudTexture(float2 position, half4 ink, float size, float stretch, float angle) {
    float2 p = turned(position, angle) / float2(size * stretch, size);
    float value = (smoothRandom(p) * 2.0 + smoothRandom(p * 2.03 + 19.0)) / 3.0;
    return ink * half(smoothstep(0.3, 0.85, value));
}

[[ stitchable ]] half4 linesTexture(float2 position, half4 ink, float spacing, float width, float angle) {
    float across = turned(position, angle).y / spacing;
    // Points from the middle of the nearest line.
    float distance = abs(across - round(across)) * spacing;
    return ink * half(inside(distance - width * 0.5));
}

[[ stitchable ]] half4 dotsTexture(float2 position, half4 ink, float spacing, float diameter, float angle, float wave) {
    float2 p = turned(position, angle);
    float2 center = (floor(p / spacing) + 0.5) * spacing;
    // The band is read at the dot's center on the screen, so each dot stays round while its neighbors swell.
    float2 onScreen = turned(center, -angle);
    float band = 0.5 + 0.5 * sin((onScreen.x + onScreen.y) / (spacing * 2.5));
    float radius = diameter * 0.5 * (1.0 - wave * band);
    return ink * half(inside(distance(p, center) - radius));
}
