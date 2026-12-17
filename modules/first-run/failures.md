# First run failures

Write these checks before the first run. They run against the generated app on an iPhone Simulator, and against the files the factory writes.

A person opens a new app, answers a few questions, one per screen, and gets to the app with those answers kept.

- A birth date is saved that the person never picked, because the wheel opened on a date and Next took it. Gate: with no change to the wheel, Next is disabled and the answers file holds no date. Kind: offline.
- A required question has no way forward, for example after the person declines to share an age range. Gate: after a declined or failed age request the screen has an enabled Next. Kind: offline.
- A person cannot go back. Gate: every screen after the first has a Back control that returns to the question before it with its answer. Kind: offline.
- The app quits halfway and the answers are gone or it starts over. Gate: a second model on the same file opens on the same question with the same answers, and a relaunch in the UI test does too. Kind: offline.
- A title does not fit at the largest text size. Gate: at accessibility size 5 on the Simulator that runs the tests, the widest word of each title fits the content width and the title fits above the button, with both numbers printed on failure. Kind: offline.
- A screen carries words the person does not need. Gate: a question with no `help` shows only its title, its control, and the button; the text field has no placeholder. Kind: offline and review.
- An app without the module carries its code or strings. Gate: no generated file of such an app names FirstRun, and its `make check` passes. Kind: offline.
- The app asks a birth date and does not say why, or the privacy manifest and the plan do not name it. Gate: validation refuses the spec without `why`; `make check` exits non-zero when `why` is removed or the manifest entry is removed. Kind: offline.
- A builder asks a birth date with a plain date or text question, so no reason and no privacy entry follow. Gate: validation refuses a date or text question whose title or help asks for a birth date. Kind: offline.
- The age sheet appears or a date of birth is collected where no question asked for it. Gate: an app with no age question has no DeclaredAgeRange import and no entitlement. Kind: offline.
- A person deletes their answers and they stay on disk. Gate: after Delete Answers the file is gone and the first run starts again. Kind: offline.
- Delete Answers looks done while the file is still there. Gate: with a folder that refuses the delete, the answers stay on screen and in the file, the phase stays where it was, and Settings says to choose Delete Answers again; after the folder allows it, the answers and the file are gone. Erase Everything ends in its failed state in the same case, and keeps the answers on screen. Kind: offline.
- An answer that could not be saved is gone at the next launch with no word. Gate: with a disk that refuses writes, the answer stays on screen, the screen says it is not saved, and the next change or the app becoming active writes it, after which the saying stops. Kind: offline.
- An answers file that cannot be read crashes the app or is overwritten. Gate: the file is renamed aside and the first run starts empty. Kind: offline.
- A builder edits the questions after release and an old answer no longer fits. Gate: a required question whose stored answer is gone or not allowed is asked again. Kind: offline.
- The watch or a widget compiles first-run code it never shows. Gate: the first-run files are only in folders the app target compiles. Kind: offline.
- The screen moves when the person asked for less motion. Gate: the first-run views add no animation or transition of their own. Kind: offline.
- VoiceOver users cannot tell what a control is or that the question changed. Gate: every control has a label, the title has the header trait, and a screen change is announced. Kind: live, on a device with VoiceOver.
- The real age sheet does not return a range for a real Apple Account. Gate: choose Share Age Range on a signed device build with the Declared Age Range capability. Kind: live.
- A text field appears in one frame while its question is still arriving. Gate: the hosted motion audit walks to the field at both text sizes without reporting a jump. When the watcher flags a field, check whether its layer draws any pixels. Kind: offline.

Evidence: screenshots in the generated app's `docs/quality/evidence/first-run/`, and the test output in the commit's report. Not covered: a birth date asked in words the validation pattern does not list, and any language other than English in that pattern.
