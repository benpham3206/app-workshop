# App Workshop

**Write one small file about your app and get a native Apple app back.** It builds and runs right away on
iPhone, and on iPad, Mac, and Apple Watch when you ask for them. Then you make it yours.

![A new app on three iPhones: Dew the droplet waits on the empty first screen, splashes apart when thrown, and the first result says "It works."](docs/starter.png)

That is a new app before anyone changed a line. Dew, the droplet, is optional. Boop it, throw it, or put your
own character in its place.

- **A real app to start from.** Swift 6, tests, search, settings, and a place for your icon. What people save
  is still there after an update, and they can export it or erase it.
- **Apple's rules, checked.** `make check` flags patterns such as asking for permission at
  launch. Each finding can show you Apple's own sentence and code that passes.
- **Your look.** You write how the app should feel. `make design` draws each idea on your first screen, and
  you pick one.
- **Private from the start.** A sensor stays out until you name it and say why. Crash reports start off.
- **Updates keep your work.** `make update` brings later fixes and leaves every file you edited alone.

It isn't 1.0 yet. Selling, Apple Vision Pro, and the upload to the App Store are still yours to build.
[RELEASE.md](RELEASE.md) lists what is missing.

This repository has no license yet, so nobody else may reuse its code until the owner chooses one. The owner has not decided which license that will be.

## What you need

- A Mac with **Xcode** and an iPhone simulator
  ([how to add one](https://developer.apple.com/documentation/xcode/downloading-and-installing-additional-xcode-components)).
- Nothing else. The tools use Python 3.9 or later, which Xcode includes.

## Quick start

Get the workshop:

```sh
git clone https://github.com/benpham3206/app-workshop.git && cd app-workshop
```

Make an app and open it in the simulator:

```sh
make init PRESET=minimal NAME="My App" SLUG=my-app OUTPUT=my-app.json
make generate CONFIG=my-app.json OUTPUT=dist/my-app STARTER=apple
cd dist/my-app
make run
```

`my-app.json` is the one small file. Before `make generate`, add `"mascot"` to its `modules` to get Dew, or
`"macos"` to its `platforms` to get a Mac app too. [This example](examples/every-field/product.json) shows
everything it can hold.

## Make it yours with Claude Code or Codex

Open `dist/my-app` in **Claude Code** or **Codex** and ask for what you want in plain words:

- *"Make this a habit tracker that feels like a paper notebook. Show me three looks and let me pick."*
- *"Put it on Apple Watch too."*
- *"Add a reminder every evening at eight."*
- *"Swap Dew for a small fox."*
- *"Check it against Apple's rules and fix what you find."*

The folder has its own instructions for agents, so they know the rules and how to check their work. The same
commands work by hand:

```sh
make run             # build it and open it in the simulator
make see             # draw every state of the first screen, side by side
make test            # run the app's tests
make check           # hold it to Apple's rules, and say what to fix and where
make release-check   # list what still stops an upload
```

## Something wrong?

| Problem | Try this |
|---|---|
| `make run` finds no simulator | Add one in Xcode under **Settings > Components**. |
| You changed `product.json` and nothing happened | In the workshop, run `make update PROJECT=dist/my-app APPLY=1`. |
| `make check` holds a rule that isn't for your app | Turn it off under `checks_off` in `product.json`, with your reason. |
| You already have an app | [Add the workshop to it](docs/GUIDE.md#bring-an-app-you-already-have). Your code stays as it is. |

## More

[App coverage](docs/research/workshop-coverage.md) lists the categories, example specs, and missing capabilities checked by `make check`.

- [The guide](docs/GUIDE.md) has the rest: choosing a look step by step, updates, and everything the workshop makes.
- [web-workshop](https://github.com/benpham3206/web-workshop) makes the app's website from the same small file.
- [AGENTS.md](AGENTS.md) is for agents that work on the workshop itself.
- [SECURITY.md](SECURITY.md) says where to report a security hole.
