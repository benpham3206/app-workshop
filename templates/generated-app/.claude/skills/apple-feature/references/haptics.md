# Haptics

- Use platform system feedback for supported actions. Let the system decide what can play, and check Core Haptics capabilities before starting a custom engine. A device-name check can hide feedback through an accessory. The action must still work on hardware with no available feedback.
- Give the app one strength setting with Off and pass built-in and custom feedback through it. Use a fake player to check that Off emits nothing and that one tap emits once. Check how the effects feel on authorized hardware before making claims about them.
- Ask the audio owner before a custom pattern starts an engine or changes session state. Start feedback during a recording and confirm the recording still receives audio. See [Audio](audio.md) for route and interruption checks.
