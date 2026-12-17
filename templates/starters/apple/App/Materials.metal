// The shaders a material is made of, each with only the knobs it reads. A texture is a color effect: it takes the ink
// color and returns it thinned to how much of the ink this point gets. A finish is a layer effect: it reads everything
// below it as a relief, where more ink stands higher, and lights it, splits light into colors on it, or shows it on a
// screen. Positions are in points. None takes a time, so a material stays still.
// `Shared/Materials/MaterialLayer.swift` names each knob.

#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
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

// MARK: Textures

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

[[ stitchable ]] half4 cellsTexture(float2 position, half4 ink, float size, float bevel) {
    float2 p = position / size;
    float2 cell = floor(p);
    float nearest = 8.0;
    float second = 8.0;
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            float2 neighbor = cell + float2(x, y);
            float2 center = neighbor + float2(randomAt(neighbor), randomAt(neighbor + 57.0));
            float away = distance(p, center);
            if (away < nearest) {
                second = nearest;
                nearest = away;
            } else if (away < second) {
                second = away;
            }
        }
    }
    // About how far inside its cell the point is, in points. A cell is full there and falls to nothing at its border.
    float inward = (second - nearest) * 0.5 * size;
    return ink * half(smoothstep(0.0, max(bevel, 0.5), inward));
}

[[ stitchable ]] half4 wavesTexture(float2 position, half4 ink, float size, float angle, float bend) {
    float2 p = turned(position, angle) / size;
    // The ridges are pushed out of line by two sizes of noise, so no two run quite alike.
    float push = (smoothRandom(p * 0.55) - 0.5) * 1.6 + (smoothRandom(p * 1.3 + 7.0) - 0.5) * 0.4;
    float ridge = 0.5 + 0.5 * cos((p.y + push * bend) * 2.0 * M_PI_F);
    // Squared, for narrow crests and broad troughs.
    return ink * half(ridge * ridge);
}

// MARK: Shared by the finishes

static half4 over(half4 top, half4 bottom) {
    return top + bottom * (1.0h - top.a);
}

/// A color at an opacity, premultiplied as a layer effect returns it.
static half4 glaze(float3 color, float alpha) {
    return half4(half3(color * alpha), half(alpha));
}

/// The sRGB values of a linear color.
static float3 encoded(float3 light) {
    return select(1.055 * pow(light, float3(1.0 / 2.4)) - 0.055, light * 12.92, light <= 0.0031308);
}

/// Which way the relief faces here, from how the ink's height changes across a point each way.
static float3 reliefNormal(SwiftUI::Layer layer, float2 position, float depth) {
    float dx = (layer.sample(position + float2(1, 0)).a - layer.sample(position - float2(1, 0)).a) * 0.5 * depth;
    float dy = (layer.sample(position + float2(0, 1)).a - layer.sample(position - float2(0, 1)).a) * 0.5 * depth;
    return normalize(float3(-dx, -dy, 1));
}

// MARK: Light

/// How much air takes out of light at each wavelength, given in micrometers.
static float3 airDepth(float3 wavelength) {
    float3 inverse = 1.0 / (wavelength * wavelength);
    return 0.008569 * inverse * inverse * (1.0 + 0.0113 * inverse + 0.00013 * inverse * inverse);
}

/// The color of direct sunlight with the sun `elevation` degrees up: what the air and a little haze let through.
static float3 sunlight(float elevation) {
    float zenith = 90.0 - elevation;
    float airMass = 1.0 / (cos(zenith * M_PI_F / 180.0) + 0.50572 * pow(96.07995 - zenith, -1.6364));
    float3 wavelength = float3(0.65, 0.55, 0.45);
    float3 through = exp(-(airDepth(wavelength) + 0.05 * pow(wavelength, float3(-1.3))) * airMass);
    return encoded(through / max3(through.r, through.g, through.b));
}

[[ stitchable ]] half4 lightFinish(float2 position, SwiftUI::Layer layer, float4 bounds,
                                   float elevation, float angle, float depth, float gloss, float amount) {
    half4 paint = layer.sample(position);
    float here = paint.a * depth;
    float3 normal = reliefNormal(layer, position, depth);
    float compass = angle * M_PI_F / 180.0;
    float2 toward = float2(sin(compass), -cos(compass));
    float rise = elevation * M_PI_F / 180.0;
    float3 sunward = float3(toward * cos(rise), sin(rise));

    // How far the relief between here and the sun stands above the ray to it, in points. It reaches 32 points.
    float blocked = 0;
    for (int step = 1; step <= 16; step++) {
        float reach = step * 2.0;
        float there = layer.sample(position + toward * reach).a * depth;
        blocked = max(blocked, there - here - reach * tan(rise));
    }
    float shadow = saturate(blocked);
    // Against flat ground, which gets `sunward.z`.
    float facing = max(dot(normal, sunward), 0.0) - sunward.z;

    float3 sun = sunlight(elevation);
    // The sky is what the air scattered out of the sunlight, so it lights the shade blue.
    float3 sky = airDepth(float3(0.65, 0.55, 0.45));
    float3 shade = encoded(sky / sky.b) * 0.3;
    float2 across = (position - bounds.xy) / bounds.zw - 0.5;
    float wash = 0.08 + 0.34 * saturate(0.5 + dot(across, toward));

    half4 result = over(glaze(sun, wash), paint);
    result = over(glaze(shade, 0.5 * max(shadow, saturate(-facing * 2.5))), result);
    result = over(glaze(mix(sun, float3(1), 0.35), saturate(facing * 1.5) * (1.0 - shadow)), result);
    float3 halfway = normalize(sunward + float3(0, 0, 1));
    float glint = pow(max(dot(normal, halfway), 0.0), 60.0) * gloss * (1.0 - shadow);
    result = over(glaze(mix(sun, float3(1), 0.6), glint), result);
    return mix(paint, result, half(amount));
}

// MARK: Foil

/// One lobe of the CIE curves: a bell with its own width on each side.
static float lobe(float wave, float center, float below, float above) {
    float t = (wave - center) * (wave < center ? below : above);
    return exp(-0.5 * t * t);
}

/// The linear sRGB color of one wavelength in nanometers, by the fit of Wyman, Sloan, and Shirley.
static float3 colorOfWave(float wave) {
    float3 cie = float3(
        1.056 * lobe(wave, 599.8, 0.0264, 0.0323) + 0.362 * lobe(wave, 442.0, 0.0624, 0.0374)
            - 0.065 * lobe(wave, 501.1, 0.0490, 0.0382),
        0.821 * lobe(wave, 568.8, 0.0213, 0.0247) + 0.286 * lobe(wave, 530.9, 0.0613, 0.0322),
        1.217 * lobe(wave, 437.0, 0.0845, 0.0278) + 0.681 * lobe(wave, 459.0, 0.0385, 0.0725));
    float3 linear = float3(dot(float3(3.2406, -1.5372, -0.4986), cie), dot(float3(-0.9689, 1.8758, 0.0415), cie),
                           dot(float3(0.0557, -0.2040, 1.0570), cie));
    return saturate(linear * 0.5);
}

[[ stitchable ]] half4 foilFinish(float2 position, SwiftUI::Layer layer, float4 bounds,
                                  float pitch, float angle, float depth, float gloss, float2 tilt, float amount) {
    half4 paint = layer.sample(position);
    float3 normal = normalize(reliefNormal(layer, position, depth) + float3(tilt * 0.5, 0));
    // The eye is one and a half widths in front of the middle, and the lamp is above and to the left.
    float2 across = (position - bounds.xy - bounds.zw * 0.5) / bounds.z;
    float3 eye = normalize(float3(-across, 1.5));
    float3 lamp = normalize(float3(-0.35, -0.55, 0.75));
    float3 both = eye + lamp;
    // The grating equation reads the part of both directions that runs along the surface and across the grooves.
    float2 along = (both - normal * dot(both, normal)).xy;
    float compass = angle * M_PI_F / 180.0;
    float path = abs(dot(along, float2(cos(compass), sin(compass))));
    float spacing = 1.0e6 / pitch;  // Nanometers between grooves, from grooves per millimeter.
    float3 diffracted = 0;
    for (int order = 1; order <= 3; order++) {
        float wave = spacing * path / order;
        if (wave > 380.0 && wave < 750.0) {
            diffracted += colorOfWave(wave) / order;
        }
    }
    float brightness = max3(diffracted.r, diffracted.g, diffracted.b);
    // The foil is a metal film, so it has a broad silver reflection where no color leaves it.
    float reflection = 1.0 - smoothstep(0.0, 1.0, length(across - float2(-0.2, -0.45) + tilt * 0.5));
    half4 result = over(glaze(float3(0.72, 0.76, 0.84), 0.08 + 0.22 * reflection), paint);
    result = over(glaze(encoded(diffracted / max(brightness, 0.001)), saturate(brightness) * 0.8), result);
    float glint = pow(max(dot(normal, normalize(lamp + eye)), 0.0), 40.0) * gloss;
    result = over(glaze(float3(1), glint), result);
    return mix(paint, result, half(amount));
}

// MARK: Screen

[[ stitchable ]] half4 screenFinish(float2 position, SwiftUI::Layer layer, float4 bounds,
                                    float curve, float fringe, float lines, float glow, float amount) {
    half4 flat = layer.sample(position);
    float2 c = (position - bounds.xy) / bounds.zw * 2.0 - 1.0;
    // A barrel: each axis bows out by the square of the distance along the other.
    float2 bowed = c * (1.0 + curve * 0.16 * c.yx * c.yx);
    if (any(abs(bowed) > 1.0)) {
        return mix(flat, half4(0), half(amount));
    }
    float2 source = position + clamp((bowed - c) * 0.5 * bounds.zw, -48.0, 48.0);
    half4 beam = layer.sample(source);
    // Red and blue land to each side of where they should.
    float red = saturate(float(layer.sample(source + float2(fringe, 0)).a - beam.a));
    float blue = saturate(float(layer.sample(source - float2(fringe, 0)).a - beam.a));
    half4 result = over(beam, over(glaze(float3(1, 0.15, 0.3), red), glaze(float3(0.1, 0.5, 1), blue)));
    half4 spill = 0;
    for (int tap = 0; tap < 8; tap++) {
        float turn = tap * M_PI_F / 4.0;
        spill += layer.sample(source + float2(cos(turn), sin(turn)) * (tap % 2 == 0 ? 3.0 : 6.0));
    }
    result = over(result, saturate(spill * half(glow * 0.25)));

    float scan = 0.5 + 0.5 * cos(source.y * 2.0 * M_PI_F / lines);
    int column = int(floor(source.x / 1.0)) % 3;
    float3 stripe = column == 0 ? float3(1, 0.45, 0.45) : column == 1 ? float3(0.45, 1, 0.45) : float3(0.45, 0.45, 1);
    result *= half(0.6 + 0.4 * scan);
    result.rgb = min(result.rgb * half3(stripe * 1.4), result.a);
    // The unlit glass still shows its scanlines and stripes.
    result = over(result, over(glaze(float3(0), (1.0 - scan) * 0.09), glaze(stripe, 0.04)));
    return mix(flat, result, half(amount));
}
