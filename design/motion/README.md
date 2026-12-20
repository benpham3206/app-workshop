# Motion

Use this spec when an app screen changes in view. It gives the motion rules for a native Apple app and the check that proves them. The identity recipe in `design/identity/` sets the character of the motion. This file sets the rules that hold for every recipe.

The rules come from two sources. Stageshow (the `stageshow` agent skill by Benji Taylor, MIT) is a set of rules for product demos on the web; the rules below are the ones that also hold in a real app, put in SwiftUI terms. The `principles-motion` skill in [Principles](https://github.com/benpham3206/principles) supplies the method for beats, setup and payoff, and proof by stills. Read it before you design a sequence longer than one transition.

## Rules

1. **Each motion has a cause.** A motion starts from an input or from a state change the person can see. Do not add motion that runs with no cause. After a motion ends, nothing moves.
2. **Feedback is immediate.** The response to a press starts on the press. Do not put a delay before feedback to make it look smooth. Only a sequence that explains something, such as onboarding, can go slower.
3. **Change only what changed.** When one value changes, move that value and keep the words around it still. Use `contentTransition(.numericText())` for a number. Give a control one fixed footprint for all its labels, so that a label change does not move its neighbors.
4. **Nothing appears or leaves in one frame.** Give each inserted view a transition, and keep a removed view until its exit ends. Put the neighbors in the same animation, so that they make room while the new view arrives.
5. **One object stays one object.** When a card opens into a screen, or a thumbnail becomes a detail view, move the same object. Use `matchedGeometryEffect` or the zoom navigation transition. Move size, position, and content as one transition. Do not stretch text; `geometryGroup()` keeps a child from animating apart from its parent.
6. **A motion can be interrupted.** A second input during a motion redirects it from its current position. Use spring animations for motion that follows a gesture. Do not block input until an animation ends.
7. **Navigation and data do not run backward.** A screen goes back only when the person goes back. A total, a list, or a progress value does not rewind in view.
8. **Each state has a resting frame.** The settled frame after a motion must show the result without the motion. This frame is the Reduce Motion design, the screenshot, and the App Store capture. Do not let a resting frame show a value in the middle of a change.
9. **Reduce Motion keeps the meaning.** Read `accessibilityReduceMotion`. Replace travel, zoom, and parallax with a short fade or with no animation. Keep the state change and the feedback.
10. **A group arrives in reading order.** Start each item 40 to 80 ms after the last one. One object arrives whole; do not stagger its parts.
11. **One accent per screen.** Mark the one moment that matters with the strongest motion. A persistent animation on a settled screen is a defect.
12. **Every action shows its start, its wait, and its end.** The press is the start. Work that takes a moment shows a spinner where the person pressed, and then a checkmark and a word, or the reason it failed. A list that changes below the fold is not the end a person sees. Use `ActionButton` for a button whose work runs in a task.

## Check

### Machine checks

Use `phaseMotion(value:)` on the stable view that draws a changing phase. The model still changes phase through its `send`. The view owns the transaction, so launch, typing, pull distance, and haptics keep their own timing. Let the branches crossfade with the default opacity transition. With Reduce Motion the same swap uses a 120 ms fade. The identity sets the ordinary timing. Keep any custom travel out of the reduced path.

Run `make check` in the generated app. It reads direct conditional overlays on `List` and `ScrollView` and checks that a pull follower reads the same pull that the scroll view supplies. It also finds simple local state branches in view builders and transactions that disable animation. It also reports a `Button` whose action starts a `Task` (rule `action-unseen`), since nothing in it shows the wait or the end. A button that calls a method which starts the task is not caught, so review that shape. In a widget or a Live Activity it reports a spinner (rule `motion-still-spinner`), which is drawn there as a ring that never turns. It leaves indirect modifiers, helper calls, compound conditions, and layout math to the running checks and review. Put a deliberate exception beside the line using `// allow <id>: <reason>`.

The iPhone and iPad Debug app accepts `-watch-motion-jumps`. Add `-outline-motion-jumps` to outline the reported frame in red for a second. The watcher compares the presentation layer at each display update. It reports full-opacity appearances and disappearances of identifiable views and layers that span at least 24 points. Before it reports a new empty text field with no border or placeholder, it checks whether the field's layer draws any pixels. It still measures changes to a backing layer across frames that share its identity. For isolated geometry changes the floor is 24 points at 60 frames per second, scaled by the time between the two frames that moved. The watcher starts a fresh comparison after a UIKit navigation or sheet transition. It tracks the clip around each layer so that leaving the visible area does not count as a sudden disappearance. The empty message also has a fixed 24 point floor for a step that the pull itself cannot explain when the spinner changes the inset. That floor is below the measured 31 point refresh fault. The audit uses the same screen walk and fails when the watcher reports a jump or records no sample timings. Its log gives the sample cost. Rendering inside one layer, offscreen changes, and subtle geometry changes still need a recording.

### Person checks

Record the same journey on a simulator and step through the frames. Read each resting frame without watching the motion first. Interrupt each motion with another input and repeat the journey with Reduce Motion on. On an iPhone, pull slowly and quickly, hold through the refresh, and release. Check that the message stays with the title, that the spinner keeps turning during the hold, and that the haptics feel the same. Measure hitches with the watcher on and off. Record the result in the Motion row of `design/NATIVE-REVIEW.md` with the path to the recording.

The watcher and the phase transaction use [CADisplayLink](https://developer.apple.com/documentation/quartzcore/cadisplaylink), [CALayer presentation](https://developer.apple.com/documentation/quartzcore/calayer/presentation()), [SwiftUI value animation](https://developer.apple.com/documentation/swiftui/view/animation(_:value:)), [rendering a layer](https://developer.apple.com/documentation/quartzcore/calayer/render(in:)), and [the opacity transition](https://developer.apple.com/documentation/swiftui/anytransition/opacity). The rendering source was checked on 2026-12-17. The other sources were checked on 2026-12-16.

## Apple references

Primary sources checked 2026-11-16. Check them again against the SDK and minimum OS of the actual app.

| API | Available from |
| --- | --- |
| [`withAnimation`](https://developer.apple.com/documentation/swiftui/withanimation(_:_:)) | iOS 13, macOS 10.15, watchOS 6, visionOS 1 |
| [`accessibilityReduceMotion`](https://developer.apple.com/documentation/swiftui/environmentvalues/accessibilityreducemotion) | iOS 13, macOS 10.15, watchOS 6, visionOS 1 |
| [`matchedGeometryEffect`](https://developer.apple.com/documentation/swiftui/view/matchedgeometryeffect(id:in:properties:anchor:issource:)) | iOS 14, macOS 11, watchOS 7, visionOS 1 |
| [`contentTransition(.numericText())`](https://developer.apple.com/documentation/swiftui/contenttransition/numerictext(countsdown:)) | iOS 16, macOS 13, watchOS 9, visionOS 1 |
| [`geometryGroup()`](https://developer.apple.com/documentation/swiftui/view/geometrygroup()) | iOS 17, macOS 14, watchOS 10, visionOS 1 |
| [Zoom navigation transition](https://developer.apple.com/documentation/swiftui/navigationtransition/zoom(sourceid:in:)) | iOS 18, watchOS 11, visionOS 2. Not on macOS. |

Design guidance: [Human Interface Guidelines: Motion](https://developer.apple.com/design/human-interface-guidelines/motion).
