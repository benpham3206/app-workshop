# Voice module

Use when a person wants to say something and keep it with a result: what the client asked for, the thing to remember on the way home, how the part sounded before it broke. They press one button, talk, and press Done. If the device can, the words appear under the recording as they are said. Both stay on the device.

## What the starter gives you

Select `voice` and the Add menu on a result gets Voice Note, next to the other kinds. It needs `attachments`, which the module list adds for you, and the `microphone` sensor in `product.json`.

- One large button records, pauses, and goes on. A bar moves with the voice and the time counts. Done keeps the recording.
- Leaving without Done keeps it too. The recording is an attachment from the moment Record is pressed, so a person who spoke and then lost the screen still has what they said.
- Pulling the sheet down does not stop the recording. A bar at the bottom of the window shows a red dot and the time, with Pause, Go On, and Done, and a tap on it brings the recorder back. The orange dot in the status bar is the system's. There is no Live Activity.
- A call, Siri, another app's sound, unplugged headphones, or a lost microphone pause the recording, and the screen says which. Go On is the person's. Other apps' sound fades while the microphone is in use and comes back after.
- Words are written on the device while the person talks, when the language's model is already installed. They can be read, selected, copied, and read by VoiceOver. If the model is still downloading, the recording works and the words come after Done. If the device has no model for the language, the recording works and the screen promises no words.
- Words are saved beside the recording, in the attachment's folder, as `transcript.txt`. The export carries that file. A second file, `.times.json`, holds where each phrase sits in the audio. The player reads it and the export does not.
- A tap on a saved voice note plays it: play, pause, back 15 seconds, speed from 0.5 to 2, and a slider. The phrase being spoken is bold, with the text scrolling to it.
- Every state has a screen: first use, recording, paused, saving, done, no microphone allowed (with a button to Settings), no microphone on this device, and a failure such as a full device, which keeps what was recorded. A person who says no keeps a working app.
- Erase Everything stops a recording that is going and removes the recordings and their words with the other attachments. Export Your Data puts each recording and its `transcript.txt` in the zip, and lists the words under `beside` for that attachment in the JSON file.

## How it works

`App/VoiceSession.swift` holds the rules and nothing else: the phases come from `core/statechart/app.json` (region `voice`), and the microphone, the speech models, and the shelf are protocols. `AppTests/VoiceScripts.swift` is a scripted device that follows the same protocols, with six scenarios. `AppTests/VoiceTests.swift` has eight tests. Six run those scenarios, one cuts a CAF file short, and one saves words through a real shelf and exports them. Each guards a break that would lose a person's recording or words, leave the microphone on, or lock them out, and that the compiler would not catch. The factory's own test, `tests/generation/test_voice_session.py`, compiles the session and the scripts without the app so that three planted faults can show the scenarios fail: an interruption that goes on recording without saying, words saved to another recording, and a full device that throws away what was recorded.

| File | Holds |
| --- | --- |
| `VoiceSession.swift` | The session: Record, Pause, Go On, Done, interruptions, the app leaving the screen, late words, erase. |
| `VoiceTranscript.swift` | Phrases, their times, and the two files they are saved in. |
| `VoiceDevice.swift` | The real microphone: `AVAudioEngine` writing a CAF file, the audio session, interruptions, route changes. |
| `VoiceSpeech.swift` | The real speech models: `SpeechAnalyzer` and `SpeechTranscriber`, and their download. |
| `VoicePlayback.swift` | Playing a recording and following its words. |
| `VoiceViews.swift` | The recorder, the bottom bar, the player, and the voice note's place on the shelf. |

## Which file survives a kill

I wrote 30 chunks of audio to a file and copied the file while the writer still had it open, as it would be if the app were killed. Run 2026-12-15 on macOS 27.3, Xcode 27.3, `AVAudioFile`, 48 kHz mono:

- CAF with 16-bit PCM: the copy opened and held 144,000 of 144,000 frames.
- m4a with AAC: the copy was 70,300 bytes and did not open (`ExtAudioFileOpenURL` failed). Closed, the same file held all 144,000 frames. An m4a is whole only after the writer closes it.

So the starter records CAF with 16-bit PCM at the microphone's own rate. `VoiceTests.aRecordingThatWasCutShortOpensWithEverythingThatWasWritten` runs the CAF case. The cost is size: about 5.8 MB a minute at 48 kHz mono, or 5.3 MB at 44.1 kHz. A builder who needs smaller files can convert after Done and keep the CAF until the conversion succeeds. This was measured on a Mac. A kill on an iPhone, on its own storage, was not run.

The shelf makes the attachment with an empty file when Record is pressed, and the recorder opens that file. An app killed before any audio arrives leaves an empty recording that opens as nothing. Done on a recording with no sound discards it.

## Words made on the device

Read in the iOS 27.3 SDK's `Speech.swiftinterface` and on the pages listed below, 2026-12-15:

- `SpeechAnalyzer` and `SpeechTranscriber` are available from iOS 26 and macOS 26, so the starter's floor holds without a fallback. watchOS is not supported.
- `SpeechTranscriber.supportedLocales` and `installedLocales` are read at run time, and the starter checks them, so no language list is written into the app. Which languages are supported is not confirmed here.
- A language's model downloads from Apple through `AssetInventory.assetInstallationRequest(supporting:)` and is kept by the system. The recording and its words are not sent anywhere. The starter starts the download when Record is pressed and shows its progress.
- `SpeechAnalyzer.analyzeSequence(from:)` reads a file. The starter uses it for words that arrive after Done, and for a recording that has none.
- Apple's sample, "Bringing advanced speech-to-text capabilities to your app", asks only for the microphone: it calls `AVCaptureDevice.requestAccess(for: .audio)` and sets `NSMicrophoneUsageDescription`. The interface has no authorization call. So the contract carries one purpose string, the microphone's. This rests on the sample and the interface and was not run on a device.
- Phrases are the unit. The transcriber's results have a time range for each result, not for each word, and the starter does not split a result.

## What you must decide

- **The reason.** `sensors.microphone` in `product.json` gives the purpose. The permission prompt shows these words, and the Add menu leaves Voice Note out when the sensor is not named. Without it, the readiness check flags the empty `NSMicrophoneUsageDescription`.
- **Recording in the background.** With `audio` under `UIBackgroundModes`, a recording goes on while the screen is locked or another app is in front. Without it, the app pauses the recording when it leaves the screen and says so. The starter reads the app's Info.plist and does the right one. Nothing adds `audio` for you. On a Mac the app is always allowed to record.
- **Where the words stop.** Which languages the app promises words for, and what it says for the rest. The starter says nothing about words for a language with no model.
- **Whether anything leaves the device.** If a recording or its words are sent anywhere, add the audio data type under `data` in `product.json`.
- **How long one note may be, and how big.** About 6 MB a minute is what a person's device pays. The starter ends a recording when the disk is full and keeps what it has. It sets no other limit.

## What did not run

Everything here compiled for iOS and macOS, and the session's rules ran in tests. None of this ran on a device, because the module's rules forbid simulators and there was no phone in reach:

- the microphone, the audio engine, and the audio session on an iPhone, iPad, or Mac
- an interruption by a call or Siri, unplugged headphones, and another app's sound fading and coming back
- `SpeechAnalyzer` live and from a file, and a model download
- `AVAudioPlayer` at each speed, and playing while another app has the speaker
- the `audio` background mode
- VoiceOver, Dynamic Type at its largest, Increase Contrast, Reduce Motion, right-to-left, and a hardware keyboard on the recorder and the player

## Not confirmed

- Whether the build setting `ENABLE_RESOURCE_ACCESS_AUDIO_INPUT`, which is in Xcode 27.3, writes `com.apple.security.device.audio-input` into a signed Mac app. The starter's Mac target is sandboxed and has no audio-input entitlement of its own, so on a Mac the microphone may be refused until the builder adds one. Apple's page: [Audio Input entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.device.audio-input), read 2026-12-15.
- The error `AVAudioFile` gives for a full disk. The starter treats a no-space error from the file, the system, or the error under it as full, and any other write error as the system stopping the recording.
- Whether `.duckOthers` fades other apps' sound when the session records and plays nothing. It is the setting Apple's page names for fading.
- Whether the iOS 27 notification and the older one both arrive for the same interruption. The starter uses the older one on iOS 26 and the newer one on iOS 27, and pauses once.
- Whether a closed file under `.completeUnlessOpen` can be opened again while the device is locked. The starter keeps the file open from Record to Done, also while paused, so it does not need to.

## Sources

- [SpeechAnalyzer](https://developer.apple.com/documentation/speech/speechanalyzer), [SpeechTranscriber](https://developer.apple.com/documentation/speech/speechtranscriber), and [AssetInventory](https://developer.apple.com/documentation/speech/assetinventory), read 2026-12-15.
- [Bringing advanced speech-to-text capabilities to your app](https://developer.apple.com/documentation/speech/bringing-advanced-speech-to-text-capabilities-to-your-app), the page and its sample project, read 2026-12-15.
- [Handling audio interruptions](https://developer.apple.com/documentation/avfaudio/handling-audio-interruptions), read 2026-12-15. It says to use `didBecomeInactiveNotification` and `resumptionRecommendationNotification` on iOS 27. `interruptionNotification` is deprecated in the iOS 27.3 SDK.
- [UIBackgroundModes](https://developer.apple.com/documentation/bundleresources/information-property-list/uibackgroundmodes), [NSMicrophoneUsageDescription](https://developer.apple.com/documentation/bundleresources/information-property-list/nsmicrophoneusagedescription), and the [Audio Input entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.device.audio-input), read 2026-12-15.
