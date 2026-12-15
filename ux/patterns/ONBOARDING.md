# First launch and feature discovery

Choose the shortest path to a first useful result. Begin with the task itself when the interface can teach its use. Add a short onboarding flow only when a real prerequisite or unfamiliar interaction makes the task unclear. Let people skip optional instruction and find it later from Help or the relevant feature.

## Decide for this app

| Question | Product decision |
| --- | --- |
| What can someone do before an account, purchase, permission, or download? | Pending |
| What is the first useful result, and how many actions reach it? | Pending |
| Which step requires explanation at the point of use? | Pending |
| What happens after Skip, Back, interruption, or relaunch? | Pending |
| Where can help be found after first launch? | Pending |

Make the result visible before offering advanced setup. Prefer a useful default over a configuration screen. Use a small contextual tip for a feature discovered later; keep it anchored to that feature. If a required resource needs a download, show what is available now and make progress and recovery clear.

## The first run module

When the app needs something from a new person before it can do its job, select the `first-run` module and declare each question under `first_run` in `product.json`. Each question is one screen: the question, one system control, and one leading action at the bottom, with a help line only when you write one. A person goes back with the system's Back button, skips what you mark optional, and changes any answer later in Settings. Every answer is saved as it is given.

- Ask only what changes what the person sees next. Apple asks for a first run that is "fast, fun, and optional" ([Onboarding](https://developer.apple.com/design/human-interface-guidelines/onboarding), read 2026-12-14).
- To know whether a person is old enough, use the `age` kind. It asks Apple's [Declared Age Range](https://developer.apple.com/documentation/declaredagerange) for a range and collects no date of birth.
- Use `birth-date` only when a range is not enough. It needs a reason, and the privacy manifest and the privacy page name the date.

## Check it

Preview a fresh install, returning user, interrupted setup, large text, screen reader, and an unavailable network. Measure time to the first result rather than counting screens alone. Check that instructional copy never promises a capability unavailable on the selected platform.

Apple sources checked 2026-09-25: [Onboarding](https://developer.apple.com/design/human-interface-guidelines/onboarding), [Offering help](https://developer.apple.com/design/human-interface-guidelines/offering-help).
