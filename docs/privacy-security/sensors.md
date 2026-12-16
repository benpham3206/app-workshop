# Live sensor readings

A person turns a sensor on in Settings and sees it work. The row shows what the sensor reads in words and in numbers with units for their region, and it keeps showing it while the row is on screen. They turn the switch off and it stops at once. The system's permission prompt appears when the switch goes on and never at launch. If they say no, the row tells them how to allow it, with a button to Settings, and the rest of the app carries on.

This page covers seven sensors that read live: motion, altitude, activity, location, proximity, the microphone, and the hinge. The other sensors in `config/capabilities/sensors.json` have a switch and a reason and no live reading yet. A sensor is on when `product.json` names it under `sensors`, and nothing else turns one on.

## What the starter gives

| Sensor | The row shows | Rate, and why | Permission | Where it reads |
| --- | --- | --- | --- | --- |
| Motion | How the device is held in words, tilt in degrees, and a heading with a compass point | Five a second. Text that changes faster than that cannot be read | Motion & Fitness, if iOS 27.2 or later asks. See "Not confirmed" | iPhone, iPad, Apple Watch |
| Altitude | Higher, lower, or level, the change in height, and air pressure | The system's. The call has no interval | Motion & Fitness, asked when updates start | iPhone, Apple Watch |
| Activity | Still, walking, running, cycling, or in a vehicle, with today's steps and distance | The system's. The calls have no interval | Motion & Fitness, asked when updates start | iPhone, Apple Watch |
| Location | Coordinates, how close they are in meters, speed when moving, and "Approximate location" when the person shared a wide area | The system's, from `CLLocationUpdate.liveUpdates(.default)`. No interval to set | While Using, never Always, and nothing in the background | iPhone, iPad, Apple Watch |
| Proximity | Whether something is close to the front of the phone | One reading when it starts and one each time the answer changes | None | iPhone |
| Microphone | A level in decibels relative to full scale, and a word for how loud | Five a second. The tap's buffer is 0.2 seconds, and the header allows 0.1 to 0.4 | Microphone | iPhone, iPad, Mac, Apple Watch |
| Hinge | The fold's status and its angle | The system's. It sends updates while the hinge moves | None | iPhone Duo on iOS 27.1 |

The microphone shows a level and nothing else. Each buffer is reduced to one number and dropped. No sound is recorded, saved, or sent. The row's note says so. The permission text is the reason in `product.json`, so the builder's words should say it too.

Location asks for While Using first. When the person shared an approximate location the row says "Approximate location", because the coordinates are the middle of a wide area. A person who said no sees the system's Share Location button under the way to Settings on iPhone and iPad. The starter has no background location and sets up no session that survives the app leaving the screen.

## How it is built

- One shape lives in `Shared/Sensors/Sensor.swift`. A reading is a value and the moment it was read. A source gives an `AsyncStream` of readings and says what the system's permission is. A `SensorReader` turns that stream into the state a row shows.
- Each sensor's own file holds its framework code and nothing else does.
- The reader owns one task that reads the stream. Turning the switch off, the row leaving the screen, the app going to the background, and Erase Everything all end that task through one function. Ending the task ends the stream, and the stream's end stops the hardware.
- The reader asks for permission only when the person turns the switch on. A switch that was on when the app launched waits with an Allow button and asks nothing until it is tapped.
- Every state of the row has words: waiting for an answer, needs permission, waiting for the first reading, reading, not allowed, restricted by the device's settings, not on this device, and stopped.
- VoiceOver hears a calmer copy of the reading that changes at most once every two seconds. A number that moves five times a second would otherwise be read out five times a second.

## What the builder decides

- The rate. Each sensor's file holds its number and its reason. Motion's interval is `MotionSource.interval`. A product that needs faster has to say why, and it pays in battery and heat.
- The words. The bands for loud, moderate, quiet, and silent, and the thresholds for higher and lower, are plain numbers next to the code that uses them.
- The sound level. It is relative to full scale and no phone's microphone is calibrated for sound pressure. A product that shows decibels as a measurement has to calibrate.
- Location's configuration. The starter uses `.default`. A product for a run or a drive can use the fitness or navigation configurations, and the system keeps the radios busier for them.
- Low Power Mode. Nothing here reacts to it. A product that reads for long can stop the reader when it turns on.
- The Mac microphone. A sandboxed Mac app reaches the microphone only with an entitlement. The factory writes it when `product.json` names the microphone sensor.

## Where each fact comes from

Each was read in the iOS 27.3 SDK that ships with Xcode 27.3 on 2026-12-15.

| Fact | File |
| --- | --- |
| The hinge has a status (closed, partially open, fully open) and an angle, and `onHingeChange(isEnabled:_:)` delivers them from iOS 27.1 | `SwiftUICore.swiftinterface` |
| UIKit has the same two values in `UIHinge`. Updates come at a pace the system sets, and the header says not to use them for layout | `UIHinge.h`, `UIHingeInteraction.h` |
| `CMMotionManager.authorizationStatus` is new in iOS and watchOS 27.2 | `CMMotionManager.h` |
| The altimeter has no interval, and each start is balanced by a stop | `CMAltimeter.h` |
| The altimeter and the activity manager are unavailable on macOS, and so is the pedometer's authorization status | `CMAltimeter.h`, `CMMotionActivityManager.h`, `CMPedometer.h` |
| Live location updates, the flags that report a denied or restricted permission or a limited accuracy, and `CLServiceSession` | `CoreLocation.swiftmodule` |
| `LocationButton` is available on iOS 15 and watchOS 8 and not on macOS. It grants location once, as Allow Once does | `CLLocationButton.h` |
| Ask for no more accuracy than the use needs | `CLLocationManager.h` |
| The tap's buffer size supports 100 to 400 ms | `AVAudioNode.h` |
| `AVAudioApplication` holds the record permission on iOS 17, macOS 14, and watchOS 10 | `AVAudioApplication.h` |
| `UIDevice` reports `proximityState` as always NO when there is no proximity detector | `UIDevice.h` |
| `ENABLE_RESOURCE_ACCESS_AUDIO_INPUT` writes the sandbox's audio input entitlement | `CoreBuildSystem.xcspec` in Xcode 27.3 |

## Not confirmed

- Whether starting raw motion shows a prompt on iOS 27.2, now that `CMMotionManager.authorizationStatus` exists. The code reads the status where it exists, and the app carries the reason either way.
- Whether the screen goes dark while proximity monitoring is on. `UIDevice.h` does not say. The row's note says it can, and a device run has to confirm the sentence.
- Whether the hinge handler runs once with the current state when `isEnabled` turns on, and what a phone that does not fold sends. No iPhone Duo and no Duo simulator was used.
- Whether the system's Share Location button works for a person who already said no. The header describes it as Allow Once and says nothing about a denied permission.
- What each sensor costs in battery, and whether Core Location lowers its own rate in Low Power Mode. No header gives either.
- The Swift spelling of the newer `installTap` that takes an error. The SDK marks it refined for Swift and ships no overlay, so the microphone uses the older call, which is deprecated in iOS 27.0 and works.
- Anything on a device. The starter compiled for iOS, macOS, and watchOS with each sensor alone and with all seven, and five tests of the reader ran on a Mac with a fake source: the switch stops the sensor, leaving the screen stops it, nothing asks before the switch, a sensor that cannot be read starts nothing, and Erase Everything stops every reader. No permission prompt, real stream, Settings button, or VoiceOver run happened, and none ran on an Apple Watch.
- The Mac microphone prompt. The built Mac app carries the `com.apple.security.device.audio-input` entitlement (read with `codesign` on 2026-12-15), but no Mac run asked for the microphone.
