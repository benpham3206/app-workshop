# Intelligence module

Use when a person's words are worth improving or condensing, and the device can do it without sending anything anywhere. On a result, the person can ask for a better title. On a list of several results, they can ask for a short summary. The device writes it as they watch. They can stop it, change it, take it, or leave it, and nothing in their results changes until they take it. Undo takes a title back.

There is no account, no server, and no key. Apple's on-device model runs on the device, and the starter never opens a network connection. The app works the same for someone who never asks.

## What the starter gives you

Selecting this module adds these files to the iPhone, iPad, and Mac app:

- `Shared/Intelligence.swift`. `Intelligence` is the one owner of a suggestion: what was asked, what has been written, and what the person did with it. It talks to an `IntelligenceModel`. `SystemIntelligence` is the live one, on `LanguageModelSession`. `ScriptedIntelligence` does what a script says, for tests and previews. The output is typed with `@Generable`, so the app never parses a reply. It streams, the person can stop it, and it ends by itself after 30 seconds.
- `App/IntelligenceViews.swift`. A Suggest Title action in the result's toolbar, a Summarize action in the list's toolbar, and a sheet. The sheet says the device wrote the words, shows them as they arrive, and ends in Use Title and Cancel for a title, or Share and Close for a summary.
- `Shared/IntelligencePhase.swift`, written from the `intelligence` region of the statechart: `idle`, `writing`, `written`, and `blocked`. `docs/ux/STATES.md` draws it.
- `FirstTask.rename`, a named change that keeps the result's id and registers Undo and Redo.
- `AppTests/IntelligenceTests.swift`. Every test uses the scripted model, so none needs Apple Intelligence.

Every reason the model is not there is a state with words and the one action that helps:

| Reason | What the person reads | The action |
| --- | --- | --- |
| The device does not have the model | Nothing. The action is not shown. | None |
| Apple Intelligence is off | Turn it on in Settings. | Open Settings |
| The model is still downloading | Try again in a little while. | Try Again |
| The language is not supported | Everything else works as before. | None |
| The text is too long | Shorten it. | None |
| The model refused | Nothing has changed. | None |
| It took too long | Nothing has changed. | Try Again |

## Facts, with the page and the day I read it

Read on 2026-12-15 in the iPhoneOS 27.3 SDK and on Apple's pages.

- Foundation Models is in iOS, iPadOS, macOS, and visionOS 26 and later. `SystemLanguageModel` is marked unavailable on watchOS in the SDK, so the live model compiles only where it exists, and an Apple Watch app gets no suggestions. SDK: `FoundationModels.swiftinterface`.
- "Before you use the model, you need to verify its availability." `SystemLanguageModel.default.availability` is `.available` or `.unavailable` with `deviceNotEligible`, `appleIntelligenceNotEnabled`, or `modelNotReady`. [SystemLanguageModel](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel). `config/capabilities/apple-rules.json` holds the same sentence as the `model-availability` rule.
- Before a call, run `supportsLocale(_:)` to verify the language. [Supporting languages and locales](https://developer.apple.com/documentation/foundationmodels/supporting-languages-and-locales-with-foundation-models).
- The model reads at most 4,096 tokens in a session, and the instructions, every prompt, and every reply count toward it. A token is three or four characters in English and one character in Japanese, Chinese, or Korean. [Generating content and performing tasks](https://developer.apple.com/documentation/foundationmodels/generating-content-and-performing-tasks-with-foundation-models). The starter refuses a title over 400 characters and reads at most the newest 40 results, 1,600 characters, of a list.
- The iOS 27 SDK deprecates `LanguageModelSession.GenerationError` for `LanguageModelError`. Not confirmed: which of the two a device on iOS 27 throws. `IntelligenceReason(_:)` reads both, and no code depends on one.
- "Clearly identify when and where you use AI." "Give them the ability to dismiss new content they don't want, and revert or retry content transformations." "Make it easy for people to refine or revert generated results." [Generative AI](https://developer.apple.com/design/human-interface-guidelines/generative-ai). The sheet says "Written by your device. It can be wrong." It has Cancel and Stop. The field is editable. Undo takes the title back.

## What to write in instructions

Instructions are yours and the model trusts them. "The model obeys prompts at a lower priority than the instructions you provide." A person's text goes in the prompt, as data, and never in the instructions: "A session obeys instructions over a prompt, so don't include input from people or any unverified input in the instructions. Using unverified input in instructions makes your app vulnerable to prompt injection attacks." [Improving the safety of generative model output](https://developer.apple.com/documentation/foundationmodels/improving-the-safety-of-generative-model-output).

`IntelligenceRequest` keeps the two apart. The instructions are a constant, the same for every title. The prompt wraps the person's text in `<text>` and `</text>`, and the text cannot hold those marks, so it cannot close its own data. A title that says "ignore your instructions" is retitled like any other. This is a layer, not a wall: Apple says some harms "might bypass both built-in framework safety layers". Add your own checks for what your product cannot afford to get wrong.

Write instructions the way Apple's page lists them: the model's role, what it should do, the style, and the safety measures. Keep them short, because they take up the 4,096 tokens. Write them in the language you write code in if Apple Intelligence supports it, and say which language to answer in.

## How to keep output short

- Ask for the length in the instructions: "one title of at most six words", "one or two short sentences". Apple: "Use phrases like 'in a single sentence' or 'in a few words' to shorten the generation time and produce shorter text."
- Type the output with `@Generable` and a short `@Guide(description:)`. Apple: names and descriptions of generable properties are model input, so keep them short.
- Set `GenerationOptions(maximumResponseTokens:)`. The starter sets 80 for a title and 200 for a summary. Not confirmed: what a hard cap does to a half-written guided structure. Set it well above the length you want, and let the instructions do the shortening.
- Tidy what comes back. `Intelligence.tidy(title:)` keeps one line, takes off quotation marks, and takes off a final period.

## How to give it tools

This module gives the model no tools. The text it needs is in the prompt, so there is nothing for a tool to fetch. Add a tool when the model has to look up what the person did not paste, such as other results. A tool is a type that conforms to `Tool`, with `@Generable` arguments, and it goes in `LanguageModelSession(model:tools:instructions:)`. [Expanding generation with tool calling](https://developer.apple.com/documentation/foundationmodels/expanding-generation-with-tool-calling). Keep each tool's description short, because it takes up context and adds latency. A tool that reads should read only what the feature needs. A tool that changes something should ask the person first: Apple's HIG says to "ask for confirmation before performing a significant action on someone's behalf". Put it behind the same take-it step as a title.

## How to check its quality

Apple's Evaluations framework "systematically" evaluates intelligence-powered features: "Define datasets, generate model responses, apply metrics, and aggregate results." It is in Xcode 27 and lists iOS, iPadOS, macOS, visionOS, and watchOS 27.0 as its first version. [Evaluations](https://developer.apple.com/documentation/evaluations). The SDK does not hold it. It sits with Testing in Xcode's platform developer frameworks, so it is for a test target. This module does not use it: the starter's floor is iOS 26, and a test that depends on it needs an availability check. Not confirmed: whether a test target with a floor of 26 links it.

To use it, make a set of real titles, in each language you ship, with some that are long, empty of meaning, or sensitive. Write pass or fail checks for what must always hold: at most six words, one line, no quotation marks, the language of the input, no refusal text. Add a model judge for what is a matter of degree, such as "is it better than the title it replaces". Run it before each release and after each OS update, because Apple updates the model in OS updates. The page lists three versions: 26.0 to 26.3, 26.4, and 27.0.

## When a server model would be needed

The on-device model fits short text. Apple lists what it is not suited to: basic math, code, and logical reasoning. A feature that reads more than 4,096 tokens, needs knowledge the device does not have, or must work for people without Apple Intelligence needs another model. The HIG: "When a feature needs more processing power or a larger context size, server-based models are worth considering." For any server, "process as much information locally as possible, and minimize what's shared", and tell the person what leaves.

This module builds none of that. Apple's two ways in, from the 2026-12-14 research and the iPhoneOS 27.3 SDK:

- `PrivateCloudComputeLanguageModel`, iOS 27 and later, with the managed entitlement `com.apple.developer.private-cloud-compute`. Apple: without it "your app crashes with a fatal error when you send the model a prompt for the first time". Apple says to fall back to the on-device model when the network is not there.
- The `LanguageModel` protocol and `LanguageModelExecutor`, iOS 27 and later, to put your own server behind the same session.

Both fit behind `IntelligenceModel`. Add a model that conforms to it, and the owner, the sheet, and the tests do not change. A server model also needs a consent screen, a privacy plan entry, and an account or a proxy that holds the key: a key never ships in the app.

## What you must decide

- Which results get a suggestion, and which of their fields the model reads. Each field added is one more thing the model sees.
- The instructions, and the language of the answer.
- Whether a suggestion may write anywhere but a title. If it does, it keeps both rules: nothing changes until the person takes it, and Undo takes it back.
- The time limit, the length of what is asked for, and how a list is cut.
- Whether the person should be able to turn suggestions off in your settings. The starter shows the action only on a device that can write, and an unused action costs nothing.
- Whether you need a server model, and what you tell people when you do.

Before implementation, test the largest text size, VoiceOver, Reduce Motion, a keyboard on iPad and Mac, right to left, the three unavailable states you can reach (Apple Intelligence off, a language it does not support, and a model that is still downloading), a title that says to ignore its instructions, and a title with no letters in it. A device and a language are the only way to see what the real model writes. The starter's tests use a script and cannot say.

Sources checked 2026-12-15: [Foundation Models](https://developer.apple.com/documentation/foundationmodels), [SystemLanguageModel](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel), [Improving the safety of generative model output](https://developer.apple.com/documentation/foundationmodels/improving-the-safety-of-generative-model-output), [Evaluations](https://developer.apple.com/documentation/evaluations), [Generative AI](https://developer.apple.com/design/human-interface-guidelines/generative-ai).
