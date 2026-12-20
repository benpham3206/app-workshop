# Architecture

App Workshop is a factory. It takes one product spec, resolves it against contracts into a plan, and writes an Apple app scaffold from that plan. `make update` carries later factory changes, and later changes to the spec, into the app.

web-workshop reads the same spec and the same plan to generate the product's site.

## Flow

```text
product.json                      the selection: one file, data only, never executed
      ↓  validate/product.py      schema, then the rules a schema cannot say
checked spec
      ↓  generate/resolve.py      reads every selected contract
plan                              targets, capabilities, entitlements, Info.plist keys,
      │                           privacy answers, public pages, gates, decisions, tests
      ↓  generate/render.py       templates + plan
generated app
      ├─ product.json             the builder's from the start; update reads it, never writes it
      ├─ resources/plan.json      the resolved plan
      ├─ resources/rules.json     code patterns and the project setting each one needs
      ├─ tools/readiness.py       `make check`: compares the app with the plan and the rules
      ├─ tools/design.py          `make design`: checks directions, derives colors, draws the board
      └─ .apple-scaffold.json     template version, selection, one hash per factory file,
                                  and a log of the files a cut-short run was writing
      ↓  generate/manifest.py update   replaces only files the builder never edited
current generated app
```

`tooling/scaffold.py` is the command line over these steps: `validate`, `plan`, `generate`, `adopt`, `update`, `migrate`, `init`, `contracts`.

## The product spec

`config/schema/product.schema.json` is the shape. Required: `schema_version` (2), `product` (name, slug), `identity` (any name; the three in `design/identity/` supply defaults, and another name gets the plain defaults), `platforms`, `modules`. Optional: `product.one_line`, `product.status`, `product.publisher`, `product.bundle_id`, `options` (one choice per module that offers choices), `data` (data the app collects beyond what its modules declare), `tokens` (six color roles, light and dark, and the look: `spacing`, `radius`, `type_scale`, `face`, `button`, `motion`, `layout`, `rows`, `haptics`, and `loading`, as `tooling/theme.py` resolves them), `material` (a recipe from `design/materials/recipes.json`, `none`, or a list of texture and finish layers), `links`, `contact`, `site`.

A version 1 `project.json` still loads: `validate/product.py` migrates it in memory, `scaffold.py migrate` prints the current form, and `update --apply` rewrites the manifest and adds `product.json`.

`product.digest` computes the SHA-256 of the spec's UTF-8 bytes under the JSON Canonicalization Scheme (RFC 8785). The factory and each app use `canonical_json.py` to sort object keys by UTF-16 code units and print numbers as ECMAScript does. Each number rounds to a double, so `1.0` and `1` give the same digest. The factory refuses numbers outside the finite double range and lone Unicode surrogates in strings or keys.

The plan carries this digest in `product_digest`. A plan whose digest does not match its spec is stale, and both `make check` and web-workshop refuse it.

## Contracts

A contract is a JSON file held to a schema in `core/contracts/`. `validate/schema.py` checks the keywords those schemas use, and a test fails when a schema uses any other.

| Contract | File | Says |
| --- | --- | --- |
| Module | `modules/<id>/contract.json` | host platforms, required and conflicting modules, frameworks, extra targets, capabilities, Info.plist keys, options (each with its third party, capabilities, and collected data), public pages, decisions, gates, tests, sources |
| Platform | `platforms/<id>/contract.json` | device family, extra compatibility documents, test matrix rows, agent rules, sources |
| Identity | `design/identity/<id>/contract.json` | name, summary, `type_design` (the system font design the app uses until a direction is chosen), `settings_entry`, and `material`; the recipe is the README beside it |
| Material recipes | `design/materials/recipes.json` | each named material: a summary and its layers. `tooling/materials.py` holds the knobs each texture and finish reads and their ranges |
| Preset | `config/presets/<id>.json` | a named starting selection for `scaffold.py init` |
| Capability vocabulary | `config/capabilities/capabilities.json` | each Xcode capability: entitlement keys, Info.plist keys, the code pattern that shows use |
| Privacy data vocabulary | `config/capabilities/data-types.json` | Apple's 35 collected data types and 6 purposes, with privacy manifest keys |
| Statechart | `core/statechart/app.json` | each region of an app that is in one phase at a time: its phases, what a person sees in each, the action that moves them on, its events, and its transitions |
| Privacy rules | `config/capabilities/privacy-rules.json` | code patterns that need a purpose string or a required-reason declaration |
| Copy rules | `config/capabilities/copy-rules.json` | text patterns that decorate, sell, or leave the person stuck, each with its source. An error code quotes the sentence on Apple's Alerts page that states it, and fails `make check`. "Are you sure", emoji in a string, selling words, and the not-just formula are advice |
| App behaviors | `core/principles/app-behaviors.json` | each rule for an app people like: the file that holds it, what the starter does, its checks, what is left for the product, and an Apple source where one says the same |

The statechart becomes code. A starter's `starter.json` maps each region to a Swift file, and `generate/statechart.py` writes that file: an enum of phases, an enum of events, and `next`, the one function that moves between them. The starter's model changes its phase only through `next`. The same chart becomes the diagram and tables in the app's `docs/ux/STATES.md`. `validate/contracts.py` refuses a chart with a phase no event reaches, a phase no event leaves, an event no phase answers, or two answers to one event.

Apple's guidance becomes checks. `config/capabilities/apple-rules.json` holds each rule with Apple's sentence, its page, the day it was read, code the rule must report, and code it must pass. `validate/contracts.py` runs every rule on its own examples and refuses one that fails. `tooling/apple_sdk.py` reads the Xcode SDK's `.swiftinterface` files and writes `config/capabilities/apple-deprecations.json`: the names Apple deprecated with the date 100000.0, which no build reports. Both reach each app in `resources/rules.json`, and `tooling/readiness.py` holds the app's Swift files and project settings to them. `tooling/apple_hig.py` keeps `core/principles/hig-coverage.json`, a digest of every Human Interface Guidelines page, so `make hig-coverage-check` can name the pages Apple changed.

The behavior rules become a page. `tooling/design_guide.py` renders them to `core/principles/APP-BEHAVIORS.md` and to each app's `docs/ux/BEHAVIORS.md`, and `validate/contracts.py` refuses a rule whose file or check does not exist.

`config/catalog.json` is the ordered index. A test fails when it and the contract files on disk differ. `validate/contracts.py` loads everything and refuses a contract that names an unknown platform, module, capability, data type, or purpose, or whose requirements form a loop.

The module README stays the prose a builder reads; it is copied to the app as `modules/<id>/CONTRACT.md`. The contract is the part a program reads. When they disagree, fix both in one change.

### Outside code

A generated app can carry code from another project as a local Swift package under `Packages/<Name>/`, so nothing is fetched at build time and the package keeps its own Swift language mode. `config/third-party.json` pins each one, held to `core/contracts/third-party.schema.json`: the commit, the day it was read, the license from its `LICENSE` file (MIT, Apache 2.0, BSD, or zlib only), what it is for, and the module, sensor, or token value that brings it in. `tooling/generate/packages.py` refuses a folder without a pin, a pin without a folder, and a package without its `Package.swift` and `LICENSE`. A package goes into an app only when the product's choices bring it, links only to the targets that compile the folders its pin names and run on its platforms, and its license shows in the app's Acknowledgements. Changes to upstream code are written in `CHANGES.md` beside its `LICENSE`.

## The plan

`generate/resolve.py` merges the selected contracts into one plan:

- A capability that two modules name is one row. It is required when any module requires it.
- Collected data from a module option and from `data` in the spec merge by type: purposes are joined, and linked and tracking are true when any source says so. `in_app_manifest` is false when only a third-party SDK collects the type, because the SDK's own manifest covers it.
- Privacy and support pages are always owed. A module can add a page with a condition.
- Each module adds its gates to `docs/quality/gates.json`, and its decisions and tests to `docs/engineering/RESOLVED-PLAN.md`.

The same spec and template version give the same plan, byte for byte. `examples/every-field/plan.json` is committed, so a contract change shows as a diff. Refresh it with `make example-plan`.

## The design step

`tooling/design.py` is one file with no imports from the factory, so it runs in the factory and ships to each app as `tools/design.py`.

```text
product.json  philosophy
      ↓  make design-brief        prints the philosophy and the direction fields
design/directions.json            one or more directions with type, color, and optional icon and beyond
      ↓  make design              stages screenshots and publishes docs/design/board/index.html
      ↓  make design-choose       replaces product.json with the chosen direction as design
product.json  design
      ↓  validate/product.py      uses design.direction_problems for the chosen direction
      ↓  generate/resolve.py      resolves plan.type and plan.tokens
plan  →  Shared/Typography.swift, AccentColor in four appearances, design/icon-brief.json, docs/design/DIRECTION.md
```

`tooling/design.py` checks each direction against the philosophy. Each choice quotes a passage or references a specific line. The board and the factory both use `tokens_of`, so hand-written `tokens` take precedence over palette derivation. The tool derives colors in OKLCH and reports contrast by use. The board publishes a new directory after the app writes every expected screenshot. A failed run leaves the previous board available.

`plan.type` contains the system `design` and `width`. Without a chosen direction the design comes from the identity's `type_design`. If the builder names a custom `face`, the plan records it and the preview and starter draw in the system design. The direction record preserves the contents of `beyond` for the builder.

The generated App Icon has a single ownership boundary at `Shared/AppIcon.icon`. A change to an existing package gives the builder ownership of the whole directory. The factory carries that ownership in its manifest and skips all package paths on later updates.

## What `make check` enforces in a generated app

- The plan was resolved from the current `product.json`.
- Every gate the plan owes is in `docs/quality/gates.json`.
- Code that uses a capability has its entitlement keys in an `.entitlements` file.
- Code that uses a module API has that module's Info.plist key.
- Code that asks for access has its purpose string, and required-reason APIs are declared.
- Every data type in `PrivacyInfo.xcprivacy` is declared in `product.json`. Once the privacy gate is done, the reverse holds too.
- Every pair of colors the plan's tokens draw as text meets Apple's contrast minimum in light, dark, and both with Increase Contrast on. A failure names the pair and its ratio.

`make release-check` runs the same tool with `--release`. It lists what in the files stops an upload: a `com.example.` bundle id, a missing or `example.com` support or privacy link, a placeholder (a file in `Shared/AppIcon.icon`, or `Shared/MascotArt.swift`) whose hash still matches `resources/placeholders.json`, a missing `ITSAppUsesNonExemptEncryption` setting, and every open gate. It exits 1 while the list has anything on it. An empty list does not approve a release; `docs/release/CHECKLIST.md` holds the rest.

## Ownership

The factory owns its generator, templates, contracts, and repository checks. `scripts/verify-repo.sh` owns the local required-file list and token policy. `scripts/security-check.sh` checks tracked secret filenames.

Use the [Principles skills](https://github.com/benpham3206/principles) for engineering method. Sales and publishing material lives in [distribution](https://github.com/benpham3206/distribution). The site, and the privacy, support, and terms pages, come from [web-workshop](https://github.com/benpham3206/web-workshop), which vendors this repository's product schema and pins its hash.

## Layers

- `core/contracts/` holds the contract schemas. `core/principles/` holds rules that apply to every product. `core/statechart/` holds the chart of phases.
- `config/` holds the catalog, the product schema, the vocabularies, the presets, the process, and the likely-failure rules.
- `design/` holds identity recipes and their contracts. An identity holds no color values; a product sets those in `tokens`.
- `ux/` holds journeys, interaction contracts, states, accessibility, and recovery patterns.
- `platforms/` and `modules/` hold one README and one contract each.
- `templates/` holds generated files. `tooling/validate/` checks data, `tooling/generate/` resolves and writes, and `tooling/readiness.py` ships with the app.
- `docs/` records app construction guidance, compatibility, the Apple guideline audit, and source navigation.

## Invariants

1. Generation never overwrites a nonempty target. ADOPT writes nothing when a conflict exists.
2. The spec and every contract are validated as data and never executed.
3. The same template version and spec produce the same plan and the same files.
4. Generated projects contain no factory internals (`tooling/`, `templates/`, `config/`). The plan and the rules are output.
5. `update` never overwrites a file the builder edited, never deletes a file, and never writes `product.json` when it exists. An edited icon package belongs to the builder as a unit. An update never writes a file inside it, including a file that the replacement left out.
6. A starter builds, tests, and launches; optional modules stay optional.
7. Security, privacy, accessibility, and data-loss protection are never simplified away.
8. A fact in a contract has a source and a check date. A rule in a schema is enforced or the schema test fails.
9. A run of `update` or `adopt` that is cut short can be run again and ends where an uncut run ends. `core/specs/FactoryUpdate.tla` checks the rule and `tests/generation/test_recovery.py` checks the code.

Protect these with the tests in `tests/generation/`. Extend the closest existing test; add a new one only for a new class of failure.
