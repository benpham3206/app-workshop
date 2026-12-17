# What the finishes are measured against

Each finish copies a real thing. This page says which traits of it the shader models, which it leaves out, and where each trait was read. Every page was read on 2026-12-16.

## Golden hour (`light`)

- The warm light falls while the sun is between 6 degrees below and 6 degrees above the horizon ([timeanddate](https://www.timeanddate.com/astronomy/golden-hour.html)).
- A low sun shines through far more air. The air mass is `1 / (cos z + 0.50572 (96.07995 - z)^-1.6364)` for a zenith angle `z` in degrees, about 38 at the horizon ([Kasten and Young, on Wikipedia](https://en.wikipedia.org/wiki/Air_mass_(astronomy))).
- Air takes out short wavelengths first. Its optical depth is `0.008569 λ^-4 (1 + 0.0113 λ^-2 + 0.00013 λ^-4)` with `λ` in micrometers (Hansen and Travis, equation 7 in [Teillet's comparison](https://openlab.citytech.cuny.edu/remote_sensing/files/2011/07/Rayleigh-Optical-Depth-Comp-from-various-sources.pdf)).
- Haze adds `β λ^-α` ([Ångström exponent](https://en.wikipedia.org/wiki/Angstrom_exponent)).

Modeled: the sun's color from those two depths at 0.65, 0.55, and 0.45 micrometers, with haze of `β` 0.05 and `α` 1.3, two values chosen by eye; blue shade, since the sky lights what the sun does not; a relief lit by its slope; shadows cast along the sun's direction; a highlight.

Added for the look, with no physics behind it: a wash of sunlight that grows toward the sun's side of the view, and how strongly each of these is mixed.

Left out: light bounced between surfaces, ozone, the soft edge the sun's width gives a shadow, and a sun below 1 degree.

## Holographic foil (`foil`)

- A grating sends each wavelength its own way: `sin θi + sin θm = mλ / d` ([diffraction grating](https://en.wikipedia.org/wiki/Diffraction_grating)). So the color follows the angle of the light and the eye.
- A wavelength becomes a color through the CIE curves, here the fit by [Wyman, Sloan, and Shirley](https://jcgt.org/published/0002/02/01/paper.pdf), then the usual XYZ to sRGB matrix.

Modeled: the first three orders of that equation at each point, for a viewer in front of the middle and a lamp above and to the left, bent by the relief and by `materialTilt`; a white glint.

Added for the look, with no physics behind it: a broad silver reflection, which stands for the metal under the grating.

Left out: how much light each order really carries, patches of differing groove direction, polarization, and thin-film color such as oil on water, which is another effect.

## Arcade monitor (`screen`)

- CRT shaders mostly draw scanlines and often a phosphor mask; some add curvature, and the ones with glow or halation add bloom ([libretro](https://docs.libretro.com/shader/crt/)).

Modeled: a barrel curve, red and blue pulled apart, scanlines, an aperture grille, and bloom.

Left out: shadow and slot masks, the glow that lingers after a phosphor is hit, and interlacing, the last two of which need time.

## What else is possible

| Material | What it takes | State |
| --- | --- | --- |
| Paper, halftone, grid, sand, water, leather, holographic foil, an arcade tube | textures, with or without a finish | built, with a recipe each |
| Silk, stone, tiles, brushed metal | the same layers in a new list | not tried |
| Pearl, oil film, soap bubble | a thin-film finish | not built |
| Frosted or rippled glass | a finish that bends what is behind it | not built |
| Relief that shifts as the device tips | parallax stepping in a finish, fed by the motion sensors | not built |
| Moving water, shimmer, a lingering phosphor | a time input, only while something is happening | not built |
| A sun that follows the clock | the `sun` knob set from the time of day | not built |
| Metal that mirrors a room, wax or jade lit from within, beams through dust, true caustics | a 3D renderer such as RealityKit, with a scene of its own | beyond a 2D shader |
