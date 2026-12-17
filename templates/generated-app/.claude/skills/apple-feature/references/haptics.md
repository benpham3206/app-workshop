# Haptics

- Use `.haptic(_:trigger:)` for a visible moment. The haptics module uses custom playback on iPhone by default. It uses Apple feedback if Core Haptics cannot play and on iPad, Mac, and Apple Watch. Use `HapticStyle.preferred` to choose Apple's feedback for all moments. The six custom patterns play on supported iPhones.
- Set one Haptic Strength in the app and pass all feedback through it. Off emits nothing. One action selects one feedback route. Check the feel and timing on an authorized device.
- Compare the moments in the Debug gallery. Use the Mixer to adjust a moment and copy the resulting Swift recipe.
- Keep the motor in its own session. Tones use the ambient category when available. Confirm a recording still receives audio during feedback. See [Audio](audio.md) for route and interruption checks.
