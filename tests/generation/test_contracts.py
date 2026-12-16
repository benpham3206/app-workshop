"""Contracts, the product spec, the resolved plan, and the checks that read them.

`test_scaffold.py` covers generation and `test_builder_files.py` covers builder files.
This file covers the data in between: a contract that breaks its schema is refused, a
selection resolves to one plan, an old selection migrates, and a generated app's
`make check` fails when its code and its plan disagree.
"""

import copy
import json
import plistlib
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import scaffold  # noqa: E402
from errors import ScaffoldError  # noqa: E402
from generate import resolve  # noqa: E402
from validate import contracts, product, schema  # noqa: E402

EXAMPLE = ROOT / "examples" / "neutral-preview" / "product.json"
FULL = ROOT / "examples" / "every-field"
V1 = {"schema_version": 1, "project": {"name": "Neutral Preview", "slug": "neutral-preview"},
      "identity": "playful-kinetic", "platforms": ["ios", "ipados", "watchos"], "modules": ["active-activity", "widgets"]}


def spec(**changes):
    base = {"schema_version": 2, "product": {"name": "Case", "slug": "case"}, "identity": "calm-precise",
            "platforms": ["ios"], "modules": []}
    return {**base, **changes}


def check(project, *arguments):
    import contextlib
    import io
    import readiness
    argv = ["--project", str(project), *map(str, arguments)]
    stdout, stderr = io.StringIO(), io.StringIO()
    with contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
        code = readiness.main(argv)
    return subprocess.CompletedProcess([sys.executable, str(project / "tools" / "readiness.py"), *argv],
                                       code, stdout.getvalue(), stderr.getvalue())


class Contracts(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.catalog = contracts.load()

    def test_every_schema_uses_only_checked_keywords(self):
        files = sorted((ROOT / "core" / "contracts").glob("*.schema.json")) + [ROOT / product.SCHEMA]
        self.assertGreaterEqual(len(files), 7)
        for path in files:
            self.assertEqual(schema.unsupported(json.loads(path.read_text())), set(), path.name)

    def test_a_chart_with_a_phase_nobody_can_reach_or_leave_is_refused(self):
        lost = {"id": "lost", "sees": "Nothing.", "action": "None"}
        breaks = {
            "no event reaches lost": lambda region: (region["states"].append(lost),
                                                     region["transitions"].append({"from": "lost", "on": "start", "to": "idle"})),
            "no event leaves failed": lambda region: region.update(
                transitions=[move for move in region["transitions"] if move["from"] != "failed"]),
            "no state answers paused": lambda region: region["events"].append({"id": "paused", "when": "Never."}),
            "idle has two answers to start": lambda region: region["transitions"].append({"from": "idle", "on": "start", "to": "failed"}),
            "unknown state: gone": lambda region: region["transitions"].append({"from": "idle", "on": "failed", "to": "gone"}),
            "unknown reserved word: none": lambda region: region["states"][0].update(id="none"),
        }
        contracts.check_chart(self.catalog.statechart)
        for message, change in breaks.items():
            broken = copy.deepcopy(self.catalog.statechart)
            change(broken["regions"][0])
            with self.assertRaisesRegex(ScaffoldError, message):
                contracts.check_chart(broken)

    def test_design_coverage_names_every_apple_principle_and_only_real_files(self):
        design = self.catalog.design
        self.assertEqual([entry["name"] for entry in design["principles"]],
                         ["Purpose", "Agency", "Responsibility", "Familiarity", "Flexibility", "Simplicity", "Craft", "Delight"])
        self.assertEqual(len(design["foundations"]), 18)
        broken = copy.deepcopy(design)
        broken["principles"][0]["app"]["held_by"] = "no/such/file.md"
        with self.assertRaisesRegex(ScaffoldError, "Purpose|purpose"):
            contracts._check_design(broken, {"product-brief"})
        broken = copy.deepcopy(design)
        broken["principles"][0]["app"]["checks"] = ["gate:no-such-gate"]
        with self.assertRaisesRegex(ScaffoldError, "unknown gate: no-such-gate"):
            contracts._check_design(broken, {"product-brief"})

    def test_every_behavior_rule_names_a_real_file_and_a_real_check(self):
        behaviors = self.catalog.behaviors
        self.assertEqual([group["name"] for group in behaviors["groups"]],
                         ["Respond instantly", "Never lose their work", "Always show where they are", "Ask at the right moment",
                          "Act like the platform", "Make it feel good, with a reason each time", "Then watch real people"])
        gates = {"device-journey", "data-safety", "native-review", "privacy", "first-flow"}
        contracts._check_behaviors(behaviors, gates)
        for change, message in (({"held_by": "no/such/file.swift"}, "press-shows-at-once is held by a file that does not exist"),
                                ({"checks": ["gate:no-such-gate"]}, "unknown gate: no-such-gate"),
                                ({"checks": ["tests/no_such_test.py"]}, "names a check that does not exist"),
                                ({"id": "respond"}, "an id repeats")):
            broken = copy.deepcopy(behaviors)
            broken["groups"][0]["rules"][0].update(change)
            with self.assertRaisesRegex(ScaffoldError, message):
                contracts._check_behaviors(broken, gates)

    def test_the_design_pages_are_what_the_data_renders(self):
        import design_guide
        for path, render in design_guide.PAGES.items():
            self.assertEqual(path.read_text(), render(self.catalog), f"{path.name} is stale; run make design-guide")

    def test_catalog_lists_exactly_the_contracts_on_disk(self):
        index = json.loads((ROOT / "config" / "catalog.json").read_text())
        on_disk = {
            "modules": sorted(path.parent.name for path in (ROOT / "modules").glob("*/contract.json")),
            "platforms": sorted(path.parent.name for path in (ROOT / "platforms").glob("*/contract.json")),
            "identities": sorted(path.parent.name for path in (ROOT / "design" / "identity").glob("*/contract.json")),
            "presets": sorted(path.stem for path in (ROOT / "config" / "presets").glob("*.json")),
        }
        for group, names in on_disk.items():
            self.assertEqual(sorted(index[group]), names, group)
        self.assertEqual(sorted(path.name for path in (ROOT / "modules").iterdir() if path.is_dir()), on_disk["modules"])

    def test_the_starter_floors_are_26_on_every_platform_it_builds(self):
        # The owner chose these floors on 2026-12-14. A generated app supports the 26 and 27 systems.
        floors = {name: self.catalog.platforms[name]["build"]["deployment_target"]
                  for name in ("ios", "ipados", "macos", "watchos")}
        self.assertEqual(floors, {"ios": "26.0", "ipados": "26.0", "macos": "26.0", "watchos": "26.0"})

    def test_platforms_that_share_a_build_setting_share_its_floor(self):
        # iPhone and iPad build in one target with one IPHONEOS_DEPLOYMENT_TARGET. The project takes
        # whichever contract it reads last, so two values would quietly drop one of them.
        floors = {}
        for name, platform in self.catalog.platforms.items():
            floors.setdefault(platform["build"]["deployment_setting"], {})[name] = platform["build"]["deployment_target"]
        for setting, values in floors.items():
            self.assertEqual(len(set(values.values())), 1, f"{setting} differs between {values}")

    def test_no_availability_check_in_the_templates_names_a_system_at_or_below_its_floor(self):
        # A check for a system the app already requires always passes, so its other branch is dead code.
        floor = {"iOS": "ios", "iPadOS": "ipados", "macOS": "macos", "watchOS": "watchos", "visionOS": "visionos"}
        version = lambda text: tuple(int(part) for part in text.split("."))
        found = []
        for path in sorted((ROOT / "templates").rglob("*.swift")):
            for line_number, line in enumerate(path.read_text().splitlines(), 1):
                for check in re.findall(r"(?:#available|#unavailable|@available)\(([^)]*)\)", line):
                    for system, number in re.findall(r"\b(iOS|iPadOS|macOS|watchOS|visionOS) (\d+(?:\.\d+)*)", check):
                        lowest = self.catalog.platforms[floor[system]]["build"]["deployment_target"]
                        if version(number) <= version(lowest):
                            found.append(f"{path.relative_to(ROOT)}:{line_number} checks {system} {number}, floor {lowest}")
        self.assertEqual(found, [])

    def test_a_contract_that_breaks_its_schema_is_named(self):
        module_schema = json.loads((ROOT / "core" / "contracts" / "module.schema.json").read_text())
        good = self.catalog.modules["commerce"]
        self.assertEqual(schema.problems(good, module_schema), [])
        cases = {
            "is missing gates": {key: value for key, value in good.items() if key != "gates"},
            "has an unknown key: price": {**good, "price": 1},
            "hosts needs at least 1 item(s)": {**good, "hosts": []},
            "gates[0].question does not match": {**good, "gates": [{"id": "g", "question": "No question mark"}]},
            "options[0].default must be boolean": {**good, "options": [{**good["options"][0], "default": "yes"}]},
            "schema_version must be 1": {**good, "schema_version": 2},
            "tests repeats an item": {**good, "tests": ["Same", "Same"]},
        }
        for expected, broken in cases.items():
            with self.subTest(expected=expected):
                self.assertTrue(any(expected in line for line in schema.problems(broken, module_schema)),
                                schema.problems(broken, module_schema))

    def test_contracts_name_only_known_things(self):
        for module in self.catalog.modules.values():
            for option in module["options"]:
                for use in option["data"]:
                    self.assertIn(use["type"], self.catalog.data_types)
        self.assertEqual(len(self.catalog.data_types), 35)
        self.assertEqual(len(self.catalog.purposes), 6)
        self.assertTrue(all(item["manifest_key"].startswith("NSPrivacyCollectedDataType")
                            for item in self.catalog.data_types.values()))

    def test_every_module_readme_and_contract_agree_on_options(self):
        for name, module in self.catalog.modules.items():
            readme = (ROOT / "modules" / name / "README.md").read_text()
            for option in module["options"]:
                if option["third_party"]:
                    self.assertIn(option["third_party"]["name"].split()[-1], readme, f"{name}: {option['id']}")
            self.assertEqual(bool(module["options"]), "## Build vs. buy" in readme, name)


class ProductSpec(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.catalog = contracts.load()

    def rejects(self, value, expected, catalog=None):
        with self.assertRaises(ScaffoldError) as caught:
            product.validate(value, catalog or self.catalog)
        self.assertIn(expected, str(caught.exception))

    def test_version_1_migrates_to_the_same_selection(self):
        migrated = product.validate(copy.deepcopy(V1), self.catalog)
        self.assertEqual(migrated, json.loads(EXAMPLE.read_text()))
        self.assertEqual(product.validate(migrated, self.catalog), migrated)
        self.rejects({**V1, "extra": True}, "version 1 selection must contain exactly")
        self.rejects({**V1, "schema_version": 3}, "Unsupported schema_version")
        self.rejects({**V1, "schema_version": True}, "Unsupported schema_version")

    def test_examples_and_presets_are_valid(self):
        for path in sorted((ROOT / "examples").glob("*/product.json")):
            product.load(path, self.catalog)
        with tempfile.TemporaryDirectory() as directory:
            for name in self.catalog.presets:
                output = Path(directory) / f"{name}.json"
                scaffold.init(name, "From Preset", "from-preset", output)
                written = product.load(output, self.catalog)
                self.assertEqual(written["modules"], self.catalog.presets[name]["modules"])
                with self.assertRaises(ScaffoldError):
                    scaffold.init(name, "From Preset", "from-preset", output)
            with self.assertRaises(ScaffoldError):
                scaffold.init("no-such-preset", "X", "x", Path(directory) / "x.json")

    def test_rules_a_schema_cannot_say(self):
        self.rejects(spec(platforms=["watchos"], modules=["active-activity"]),
                     "active-activity needs iOS or iPadOS. A paired Watch")
        self.rejects(spec(options={"commerce": "storekit2"}), "not selected: commerce")
        self.rejects(spec(modules=["commerce"], options={"commerce": "paddle"}), "options.commerce must be one of: storekit2, revenuecat")
        self.rejects(spec(modules=["widgets"], options={"widgets": "any"}), "this module has no options")
        self.rejects(spec(data=[{"type": "mood", "purposes": ["analytics"], "linked": False, "tracking": False}]), "unknown type: mood")
        self.rejects(spec(data=[{"type": "name", "purposes": ["fun"], "linked": False, "tracking": False}]), "unknown purpose: fun")
        use = {"type": "name", "purposes": ["analytics"], "linked": False, "tracking": False}
        self.rejects(spec(data=[use, {**use, "linked": True}]), "lists a type twice")
        self.rejects(spec(tokens={"light": {}, "dark": {}}), "tokens.light is missing page")
        self.rejects(spec(links={"privacy": "http://example.com/"}), "links.privacy does not match")
        self.rejects(spec(product={"name": " ", "slug": "case"}), "product.name")
        self.rejects(spec(product={"name": "Case", "slug": "case", "bundle_id": "nodots"}), "product.bundle_id")
        self.rejects(spec(product={"name": "Case", "slug": "case\n"}), "product.slug")
        self.rejects(spec(product={"name": "Case\n", "slug": "case"}), "product.name")
        self.rejects(spec(product={"name": "Cash $(HOME)", "slug": "case"}), "product.name contains $(")
        self.rejects(spec(sensors={"camera": "Reads the label in ${SRCROOT} for you."}), "sensors.camera contains $(")
        self.rejects(spec(site={"home": "place"}), "set site.world to true")
        self.rejects(spec(site={"home": "poster", "world": True}), "site.home")

    def test_requires_and_conflicts_are_enforced(self):
        catalog = copy.deepcopy(self.catalog)
        catalog.modules["widgets"]["requires"] = ["app-intents"]
        catalog.modules["share"]["conflicts"] = ["sync"]
        self.rejects(spec(modules=["widgets"]), "widgets requires app-intents; add it to modules", catalog)
        product.validate(spec(modules=["widgets", "app-intents"]), catalog)
        self.rejects(spec(modules=["share", "sync"]), "share conflicts with sync; select one", catalog)

    def test_a_requirement_loop_is_refused(self):
        modules = copy.deepcopy(self.catalog.modules)
        modules["widgets"]["requires"] = ["share"]
        modules["share"]["requires"] = ["widgets"]
        with self.assertRaises(ScaffoldError) as caught:
            contracts._no_cycle(modules)
        self.assertIn("form a loop", str(caught.exception))

    def test_digest_is_the_same_for_the_same_selection(self):
        first = json.loads((FULL / "product.json").read_text())
        reordered = dict(reversed(list(first.items())))
        self.assertEqual(product.digest(first), product.digest(reordered))
        # web-workshop pins this same value for the same text; see its tests/factory.test.mjs.
        self.assertEqual(product.digest({"schema_version": 2, "product": {"name": "Café “Ü” 🙂", "slug": "cafe"}}),
                         "820a3f0e6d021ba7f24fb8072783dd13a1ab7e9816c3b08d637aa9a4a7a87a09")

    def test_site_canonical_json_and_digest(self):
        value = json.loads(
            '{"schema_version":2,"product":{"name":"Numbers","slug":"numbers"},"beyond":[{"duration":1.0,'
            '"count":1,"small":0.000001,"smaller":1e-7,"big":1e21,"under":1e20,"long":123456789012345680000,'
            '"tenth":0.1,"zero":-0.0,"huge":1.5e300,"hundred":100,"half":2.5,"negative":-12.75}],"￿":1,"😀":2}')
        expected = (
            '{"beyond":[{"big":1e+21,"count":1,"duration":1,"half":2.5,"huge":1.5e+300,"hundred":100,'
            '"long":123456789012345680000,"negative":-12.75,"small":0.000001,"smaller":1e-7,"tenth":0.1,'
            '"under":100000000000000000000,"zero":0}],"product":{"name":"Numbers","slug":"numbers"},'
            '"schema_version":2,"😀":2,"￿":1}')
        self.assertEqual(product.canonical(value), expected.encode("utf-8"))
        self.assertEqual(product.digest(value), "9d9685d4b7fb3c814f7efbf3f00a2d2d7a440ce5fff5fd09810fbadd22f210a3")

    def test_canonical_numbers_round_to_double(self):
        self.assertEqual(product.canonical([True, False, None, 2**53 + 1, -1e-6, 5e-324, 1.7976931348623157e308]),
                         b'[true,false,null,9007199254740992,-0.000001,5e-324,1.7976931348623157e+308]')

    def test_invalid_canonical_values_are_refused(self):
        for value in (10**400, float("inf"), float("-inf"), float("nan")):
            with self.subTest(value=value), self.assertRaisesRegex(ScaffoldError, "finite"):
                product.canonical({"beyond": [value]})
        for value in ("\ud800", {"\udfff": 1}):
            with self.subTest(value=value), self.assertRaisesRegex(ScaffoldError, "surrogate"):
                product.canonical(value)
        self.rejects(spec(product={"name": "Case\ud800", "slug": "case"}), "surrogate")


class Plan(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.catalog = contracts.load()
        cls.full = resolve.resolve(product.load(FULL / "product.json", cls.catalog), cls.catalog)

    def test_the_committed_plan_is_what_the_factory_resolves(self):
        """A contract change shows up as a diff in examples/every-field/plan.json. Run `make example-plan`."""
        self.assertEqual(json.loads((FULL / "plan.json").read_text()), self.full)
        again = resolve.resolve(product.load(FULL / "product.json", self.catalog), self.catalog)
        self.assertEqual(json.dumps(again), json.dumps(self.full))

    def test_every_plan_holds_to_the_plan_schema(self):
        """The plan is the interface web-workshop reads, so its shape is a contract too."""
        plan_schema = json.loads((ROOT / "core" / "contracts" / "plan.schema.json").read_text())
        for path in sorted((ROOT / "examples").glob("*/product.json")):
            plan = resolve.resolve(product.load(path, self.catalog), self.catalog)
            self.assertEqual(schema.problems(plan, plan_schema), [], path)
        for name, preset in self.catalog.presets.items():
            plan = resolve.resolve(spec(platforms=preset["platforms"], modules=preset["modules"], options=preset["options"]), self.catalog)
            self.assertEqual(schema.problems(plan, plan_schema), [], name)
        every = spec(platforms=list(self.catalog.platforms), modules=list(self.catalog.modules))
        for module in self.catalog.modules.values():
            for option in module["options"]:
                chosen = {**every, "options": {module["id"]: option["id"]}}
                self.assertEqual(schema.problems(resolve.resolve(chosen, self.catalog), plan_schema), [], option["id"])
        without_gates = {key: value for key, value in self.full.items() if key != "gates"}
        self.assertEqual(schema.problems(without_gates, plan_schema), ["the file is missing gates"])

    def test_options_set_capabilities_data_and_third_parties(self):
        plan = self.full
        chosen = {item["id"]: item["option"] for item in plan["modules"]}
        self.assertEqual(chosen, {"accounts": "apple", "commerce": "revenuecat", "first-run": None, "notifications": "apns",
                                  "sync": "cloudkit", "widgets": None})
        capabilities = {item["id"]: item for item in plan["capabilities"]}
        # sync needs push always; notifications (apns) needs it too: one row, required, both modules.
        self.assertTrue(capabilities["push-notifications"]["required"])
        self.assertEqual(capabilities["push-notifications"]["modules"], ["notifications", "sync"])
        # The widgets read a snapshot the app writes into the group's folder, so the group is always needed with them.
        self.assertTrue(capabilities["app-groups"]["required"])
        self.assertEqual(capabilities["app-groups"]["modules"], ["widgets"])
        self.assertIn("aps-environment", plan["entitlements"])
        self.assertIn("com.apple.security.application-groups", plan["entitlements"])
        self.assertEqual(plan["targets"], ["app", "widget-extension"])
        self.assertEqual([party["name"] for party in plan["privacy"]["third_parties"]], ["RevenueCat"])
        self.assertEqual([item["page"] for item in plan["legal_pages"]], ["privacy", "support", "terms"])
        self.assertEqual(plan["product"]["bundle_id"], "com.example.every-field")

    def test_declared_data_merges_with_module_data(self):
        collected = {item["type"]: item for item in self.full["privacy"]["collected"]}
        self.assertEqual(list(collected), ["email-address", "user-id", "device-id", "purchase-history", "other-data-types"])
        history = collected["purchase-history"]
        self.assertEqual([purpose["id"] for purpose in history["purposes"]], ["app-functionality", "analytics"])
        self.assertTrue(history["linked"])  # the module says false, product.json says true
        self.assertEqual(history["declared_by"], ["commerce (revenuecat)", "product.json"])
        self.assertTrue(history["in_app_manifest"])
        alone = resolve.resolve(spec(modules=["commerce"], options={"commerce": "revenuecat"}), self.catalog)
        self.assertFalse(alone["privacy"]["collected"][0]["in_app_manifest"])  # only the SDK collects it
        self.assertFalse(alone["privacy"]["collected"][0]["linked"])
        default = resolve.resolve(spec(modules=["commerce"]), self.catalog)
        self.assertEqual(default["privacy"]["collected"], [])
        self.assertEqual(default["modules"][0]["option"], "storekit2")
        tracked = resolve.resolve(spec(data=[{"type": "device-id", "purposes": ["third-party-advertising"],
                                              "linked": True, "tracking": True}]), self.catalog)
        self.assertTrue(tracked["privacy"]["tracking"])

    def test_the_empty_selection_owes_only_the_base(self):
        plan = resolve.resolve(spec(), self.catalog)
        for key in ("modules", "capabilities", "entitlements", "info_plist", "decisions", "tests"):
            self.assertEqual(plan[key], [], key)
        self.assertEqual([gate.get("module") for gate in plan["gates"]], [None] * len(plan["gates"]), "only platform gates")
        self.assertEqual(plan["targets"], ["app"])
        self.assertEqual(plan["product"]["bundle_id"], "com.example.case")
        self.assertEqual(plan["product"]["status"], "in-development")

    def test_an_iphone_selection_owes_the_iphone_duo_gates(self):
        """Any iPhone app also runs on iPhone Duo, so the gates come with the platform, not with a module."""
        ids = lambda platforms: [gate["id"] for gate in resolve.resolve(spec(platforms=platforms), self.catalog)["gates"]]
        self.assertEqual(ids(["ios"]), ["iphone-duo-poses", "iphone-duo-screenshots"])
        self.assertEqual(ids(["macos"]), [])

    def test_plan_command_and_generated_plan_agree(self):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "app"
            self.assertEqual(scaffold.main(["generate", "--config", str(FULL / "product.json"), "--output", str(output)]), 0)
            self.assertEqual(json.loads((output / "resources" / "plan.json").read_text()), self.full)
            self.assertEqual(json.loads((output / "product.json").read_text()), json.loads((FULL / "product.json").read_text()))
            gates = [gate["id"] for gate in json.loads((output / "docs" / "quality" / "gates.json").read_text())["gates"]]
            self.assertEqual(len(gates), len(set(gates)))
            self.assertEqual(gates[-len(self.full["gates"]):], [gate["id"] for gate in self.full["gates"]])
            page = (output / "docs" / "engineering" / "RESOLVED-PLAN.md").read_text()
            self.assertIn("| Push Notifications | Yes | `aps-environment` | notifications, sync |", page)
            self.assertIn("RevenueCat (commerce)", page)
            privacy = (output / "docs" / "privacy" / "PLAN.md").read_text()
            self.assertIn("| Purchase history | App functionality, Analytics | RevenueCat |", privacy)
            self.assertNotIn("| Pending |", privacy)
            manifest = json.loads((output / scaffold.MANIFEST).read_text())
            self.assertNotIn("product.json", manifest["files"])
            result = check(output)
            self.assertEqual(result.returncode, 0, result.stdout)
            # Nine base gates, ten from modules and platforms, and one for each of the two sensors.
            self.assertIn("Gates: 0 of 21 done", result.stdout)
            self.assertIn("[ ] sensor-camera", result.stdout)


class UpdateFromTheSpec(unittest.TestCase):
    def generate(self, directory, config=EXAMPLE, starter=None):
        output = Path(directory) / "app"
        arguments = ["generate", "--config", str(config), "--output", str(output)]
        self.assertEqual(scaffold.main(arguments + (["--starter", starter] if starter else [])), 0)
        return output

    def test_a_version_1_project_migrates_on_update(self):
        with tempfile.TemporaryDirectory() as directory:
            output = self.generate(directory)
            # Put the project back to what an older factory left: a version 1 manifest and no spec or plan.
            manifest_path = output / scaffold.MANIFEST
            manifest = json.loads(manifest_path.read_text())
            manifest["selection"] = copy.deepcopy(V1)
            for relative in ("resources/plan.json", "resources/rules.json", "docs/engineering/RESOLVED-PLAN.md"):
                (output / relative).unlink()
                del manifest["files"][relative]
            (output / "product.json").unlink()
            manifest_path.write_text(json.dumps(manifest))
            self.assertEqual(check(output).returncode, 2)
            dry = scaffold.update(output)
            self.assertEqual(sorted(dry["add"]), ["docs/engineering/RESOLVED-PLAN.md", "product.json",
                                                  "resources/plan.json", "resources/rules.json"])
            self.assertFalse(dry["reselected"])
            self.assertFalse((output / "product.json").exists())
            scaffold.update(output, apply=True)
            self.assertEqual(json.loads(manifest_path.read_text())["selection"], json.loads(EXAMPLE.read_text()))
            self.assertEqual(json.loads((output / "product.json").read_text()), json.loads(EXAMPLE.read_text()))
            self.assertEqual(check(output).returncode, 0, check(output).stdout)
            self.assertEqual(scaffold.update(output), {"add": [], "update": [], "conflict": [], "retired": [],
                                                       "diffs": [], "reselected": False,
                                                       "retired_starter": None, "starter": None, "unbuilt": [],
                                                       "unbuildable": None, "floors": []})

    def test_editing_product_json_reselects_without_touching_edits(self):
        with tempfile.TemporaryDirectory() as directory:
            output = self.generate(directory)
            brief = output / "docs" / "product" / "BRIEF.md"
            brief.write_text("The builder's brief.\n")
            chosen = json.loads((output / "product.json").read_text())
            chosen["modules"] = ["commerce", "widgets"]
            chosen["options"] = {"commerce": "revenuecat"}
            # Any formatting the builder likes: update reads the file and never rewrites it.
            (output / "product.json").write_text(json.dumps(chosen))
            stale = check(output)
            self.assertEqual(stale.returncode, 2)
            self.assertIn("product.json changed after resources/plan.json was resolved", stale.stdout)

            dry = scaffold.update(output)
            self.assertTrue(dry["reselected"])
            self.assertIn("modules/commerce/CONTRACT.md", dry["add"])
            self.assertIn("docs/quality/gates.json", dry["update"])
            self.assertEqual(dry["retired"], ["modules/active-activity/CONTRACT.md"])
            self.assertNotIn("product.json", dry["add"] + dry["update"] + dry["conflict"])
            scaffold.update(output, apply=True)
            self.assertEqual((output / "product.json").read_text(), json.dumps(chosen))
            self.assertEqual(brief.read_text(), "The builder's brief.\n")
            self.assertTrue((output / "modules" / "active-activity" / "CONTRACT.md").is_file())  # retired, never deleted
            gates = [gate["id"] for gate in json.loads((output / "docs" / "quality" / "gates.json").read_text())["gates"]]
            self.assertIn("commerce-purchase-paths", gates)
            self.assertNotIn("active-activity-ends", gates)
            self.assertEqual(json.loads((output / scaffold.MANIFEST).read_text())["selection"]["modules"], ["commerce", "widgets"])
            self.assertEqual(check(output).returncode, 0, check(output).stdout)

    def test_an_edited_gate_file_keeps_its_edits_and_the_check_names_the_missing_gate(self):
        with tempfile.TemporaryDirectory() as directory:
            output = self.generate(directory)
            gates_path = output / "docs" / "quality" / "gates.json"
            gates = json.loads(gates_path.read_text())
            gates["gates"][0].update(status="done", evidence=["docs/product/BRIEF.md"])
            gates_path.write_text(json.dumps(gates, indent=2) + "\n")
            chosen = json.loads((output / "product.json").read_text())
            chosen["modules"].append("sync")
            (output / "product.json").write_text(json.dumps(chosen, indent=2) + "\n")
            plan = scaffold.update(output, apply=True)
            self.assertIn("docs/quality/gates.json", plan["conflict"])
            self.assertEqual(json.loads(gates_path.read_text()), gates)
            result = check(output)
            self.assertEqual(result.returncode, 2)
            self.assertIn("is missing a gate the sync module owes: sync-conflicts", result.stdout)

    def test_an_invalid_product_json_stops_update_and_writes_nothing(self):
        with tempfile.TemporaryDirectory() as directory:
            output = self.generate(directory)
            before = {path: path.read_bytes() for path in output.rglob("*") if path.is_file()}
            (output / "product.json").write_text('{"schema_version": 2, "modules": ["teleport"]}')
            before[output / "product.json"] = (output / "product.json").read_bytes()
            with self.assertRaises(ScaffoldError) as caught:
                scaffold.update(output, apply=True)
            self.assertIn("product.json:", str(caught.exception))
            self.assertEqual({path: path.read_bytes() for path in output.rglob("*") if path.is_file()}, before)

    def test_adopt_keeps_a_matching_product_json_and_refuses_a_different_one(self):
        with tempfile.TemporaryDirectory() as directory:
            app = Path(directory) / "existing"
            app.mkdir()
            (app / "product.json").write_text(json.dumps(json.loads(EXAMPLE.read_text())))
            kept = (app / "product.json").read_bytes()
            scaffold.adopt(scaffold.load_config(EXAMPLE), app)
            self.assertEqual((app / "product.json").read_bytes(), kept)
            self.assertEqual(check(app).returncode, 0, check(app).stdout)
            other = Path(directory) / "other"
            other.mkdir()
            (other / "product.json").write_text(json.dumps(spec()))
            with self.assertRaises(ScaffoldError):
                scaffold.adopt(scaffold.load_config(EXAMPLE), other)
            self.assertEqual(sorted(path.name for path in other.iterdir()), ["product.json"])


class CodeAgainstThePlan(unittest.TestCase):
    """`make check` in a generated app with code: the project settings must match what the code uses."""

    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.app = Path(self.directory.name) / "app"
        self.assertEqual(scaffold.main(["generate", "--config", str(EXAMPLE), "--output", str(self.app), "--starter", "apple"]), 0)
        self.assertEqual(check(self.app).returncode, 0, check(self.app).stdout)

    def code(self, text):
        (self.app / "App" / "Added.swift").write_text(text)

    def failures(self):
        result = check(self.app)
        self.assertEqual(result.returncode, 2, result.stdout)
        return result.stdout

    def test_a_capability_in_code_needs_its_entitlement(self):
        self.code('import CloudKit\nlet container = CKContainer.default()\n')
        out = self.failures()
        self.assertIn("Code uses iCloud with CloudKit, but no .entitlements file sets com.apple.developer.icloud-services", out)
        self.assertIn("com.apple.developer.icloud-container-identifiers", out)
        (self.app / "App" / "App.entitlements").write_bytes(plistlib.dumps({
            "com.apple.developer.icloud-services": ["CloudKit"],
            "com.apple.developer.icloud-container-identifiers": ["iCloud.com.example.neutral-preview"]}))
        self.assertEqual(check(self.app).returncode, 0, check(self.app).stdout)

    def test_a_module_api_in_code_needs_its_info_plist_key(self):
        # The starter sets the key for a selected module. Take it out, as a hand edit could.
        project = self.app / "App.xcodeproj" / "project.pbxproj"
        generated = project.read_text()
        project.write_text("".join(line for line in generated.splitlines(keepends=True)
                                   if "INFOPLIST_KEY_NSSupportsLiveActivities" not in line))
        self.code('import ActivityKit\nstruct Ride: ActivityAttributes {\n  struct ContentState: Codable, Hashable {}\n}\n')
        self.assertIn("Code uses the active-activity module's API, but Info.plist does not set NSSupportsLiveActivities", self.failures())
        project.write_text(generated)
        self.assertEqual(check(self.app).returncode, 0)

    def test_the_privacy_manifest_and_the_spec_must_agree(self):
        manifest_path = self.app / "App" / "PrivacyInfo.xcprivacy"
        manifest = plistlib.loads(manifest_path.read_bytes())
        manifest["NSPrivacyCollectedDataTypes"] = [{
            "NSPrivacyCollectedDataType": "NSPrivacyCollectedDataTypeEmailAddress",
            "NSPrivacyCollectedDataTypeLinked": True, "NSPrivacyCollectedDataTypeTracking": False,
            "NSPrivacyCollectedDataTypePurposes": ["NSPrivacyCollectedDataTypePurposeAppFunctionality"]}]
        manifest["NSPrivacyTracking"] = True
        manifest_path.write_bytes(plistlib.dumps(manifest))
        out = self.failures()
        self.assertIn("PrivacyInfo.xcprivacy declares NSPrivacyCollectedDataTypeEmailAddress, but product.json does not", out)
        self.assertIn("sets NSPrivacyTracking, but product.json declares no tracking", out)

        # Declare both in the spec; the factory resolves a new plan; the check passes again.
        chosen = json.loads((self.app / "product.json").read_text())
        chosen["data"] = [{"type": "email-address", "purposes": ["app-functionality"], "linked": True, "tracking": True},
                          {"type": "name", "purposes": ["app-functionality"], "linked": True, "tracking": False}]
        (self.app / "product.json").write_text(json.dumps(chosen, indent=2) + "\n")
        scaffold.update(self.app, apply=True)
        self.assertEqual(check(self.app).returncode, 0, check(self.app).stdout)

        # The spec also declares name. That is owed only once the privacy gate claims to be done.
        gates_path = self.app / "docs" / "quality" / "gates.json"
        gates = json.loads(gates_path.read_text())
        for gate in gates["gates"]:
            if gate["id"] == "privacy":
                gate.update(status="done", evidence=["docs/privacy/PLAN.md"])
        gates_path.write_text(json.dumps(gates, indent=2) + "\n")
        self.assertIn("The privacy gate is done, but PrivacyInfo.xcprivacy does not declare NSPrivacyCollectedDataTypeName (Name)",
                      self.failures())

    def test_layout_tied_to_one_device_is_reported(self):
        """Code that sizes from a screen, a device kind, or an orientation breaks on iPhone Duo and in a resized window."""
        for code, problem in (
            ("let width = UIScreen.main.bounds.width", "sizes from the main screen"),
            ("if UIDevice.current.userInterfaceIdiom == .pad { }", "chooses a layout by device kind"),
            ("if UIDevice.current.orientation.isLandscape { }", "chooses a layout by device orientation"),
            ("if proxy.size.height == 844 { }", "compares a size with one iPhone's screen"),
        ):
            with self.subTest(code=code):
                self.code(f"import SwiftUI\nfunc layout() {{ {code} }}\n")
                self.assertIn(problem, self.failures())
        self.code("import SwiftUI\nstruct Wide: View { @Environment(\\.horizontalSizeClass) var width\n var body: some View { Text(\"ok\") } }\n")
        self.assertEqual(check(self.app).returncode, 0, "size classes are the supported way")

    def test_an_app_owes_the_files_of_the_starter_it_was_made_from(self):
        (self.app / "scripts" / "run.sh").rename(self.app / "scripts" / "simulator.sh")
        self.assertIn("Missing scripts/run.sh", self.failures())
        # An app made from the starter before this one keeps that starter's script.
        manifest_path = self.app / scaffold.MANIFEST
        manifest = json.loads(manifest_path.read_text())
        manifest["starter"] = "ios"
        manifest_path.write_text(json.dumps(manifest))
        self.assertEqual(check(self.app).returncode, 0, check(self.app).stdout)
        (self.app / "scripts" / "simulator.sh").unlink()
        self.assertIn("Missing scripts/simulator.sh", self.failures())

    def test_a_line_that_is_not_layout_says_why(self):
        """A camera turns its picture by the device's orientation. That is not a layout choice, and the line says so."""
        turn = "let turned = UIDevice.current.orientation.isLandscape"
        self.code(f"import UIKit\nfunc picture() {{\n    {turn} // not layout: turns the recorded picture\n}}\n")
        self.assertEqual(check(self.app).returncode, 0, check(self.app).stdout)
        self.code(f"import UIKit\nfunc picture() {{\n    {turn} // not layout: ok\n}}\n")
        self.assertIn("chooses a layout by device orientation", self.failures(), "a reason shorter than 12 characters is no reason")
        self.code(f"import UIKit\nfunc picture() {{\n    {turn}\n}}\n")
        self.assertIn("end it with `// not layout: <why>`", self.failures())

    def test_copy_advice_is_named_with_its_line_and_never_fails_the_check(self):
        """A rule from the UI-smells gist is advice. A builder may want the emoji or the phrase, so the check passes."""
        self.code('import SwiftUI\nlet wait = Text("Not just yet")\nlet seed = Text("\U0001F331 Plant a seed")\n'
                  'let morning = Text("Streamline your morning")\n')
        result = check(self.app)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("Structure: checked", result.stdout)
        for line, problem in ((2, "uses the not-just-this-but-that formula"), (3, "holds an emoji or a pictograph"),
                              (4, "sells instead of saying what happens")):
            self.assertIn(f"Note. App/Added.swift:{line}: text {problem}", result.stdout)
        self.code('import SwiftUI\nlet body = """\n    It is not just a list.\n    """\n')
        self.assertIn("Note. App/Added.swift:3: text uses the not-just-this-but-that formula", check(self.app).stdout)
        self.code('import SwiftUI\nfunc streamline() {}\nlet title = Text("Notes")\n')
        self.assertNotIn("Note. App/Added.swift", check(self.app).stdout, "a name outside quotes is not copy")
        self.code('let key = "seamless-mode" // not copy: a settings key that people never see\n')
        self.assertNotIn("Note. App/Added.swift", check(self.app).stdout)
        self.code('let key = "seamless-mode" // not copy: ok\n')
        self.assertIn("end the line with `// not copy: <why>`", check(self.app).stdout)

    def test_a_copy_rule_fails_the_check_only_when_it_quotes_the_apple_sentence_that_states_it(self):
        """Apple's Alerts page says an alert title is never an error code, so that match fails.

        The same page asks for an alert before an uncommon action that cannot be undone. "Are you sure"
        can be the right words there, so that match is advice.
        """
        self.code('import SwiftUI\nlet ask = Text("Are you sure you want to delete your account?")\n')
        asked = check(self.app)
        self.assertEqual(asked.returncode, 0, asked.stdout)
        self.assertIn("Note. App/Added.swift:2: text asks the person to confirm", asked.stdout)
        self.code('import SwiftUI\nlet failed = Text("Error 500")\n')
        self.assertIn("App/Added.swift:2: text shows an error code instead of what to do", self.failures())
        self.code('let log = "error code 5001" // not copy: a log line that people never see\n')
        self.assertEqual(check(self.app).returncode, 0, check(self.app).stdout)

    def test_each_copy_rule_names_a_source_and_only_apple_rules_fail(self):
        rules = json.loads((ROOT / "config" / "capabilities" / "copy-rules.json").read_text())
        listed = {source["url"] for source in rules["sources"]}
        for rule in rules["rules"]:
            with self.subTest(rule["problem"]):
                self.assertIn(rule["source"], listed)
        failing = {rule["problem"] for rule in rules["rules"] if "apple" in rule}
        self.assertEqual(failing, {"shows an error code instead of what to do"})
        contracts.check_copy(rules)
        apple = next(index for index, rule in enumerate(rules["rules"]) if "apple" in rule)
        for message, change in (("names no listed source", lambda rule: rule.pop("source")),
                                ("names no listed source", lambda rule: rule.update(source="https://example.com/a-page")),
                                ("quotes a sentence, so its source is an Apple page", lambda rule: rule.update(
                                    source="https://gist.github.com/birep/bb865b2799d3f86d55fde62d7911afbb")),
                                ("quotes no sentence", lambda rule: rule.update(apple=" "))):
            broken = json.loads(json.dumps(rules))
            change(broken["rules"][apple])
            with self.subTest(message), self.assertRaisesRegex(ScaffoldError, message):
                contracts.check_copy(broken)

    def test_a_copy_rule_with_no_source_fails_as_it_did_before_rules_named_one(self):
        """An app can hold an older rules.json beside a newer check. Its Apple rules must not turn into advice."""
        rules_path = self.app / "resources" / "rules.json"
        rules = json.loads(rules_path.read_text())
        for rule in rules["copy"]:
            rule.pop("source", None)
        rules_path.write_text(json.dumps(rules))
        self.code('import SwiftUI\nlet ask = Text("Are you sure you want to delete this?")\nlet failed = Text("Error 500")\n')
        failures = self.failures()
        self.assertIn("App/Added.swift:2: text asks the person to confirm", failures)
        self.assertIn("App/Added.swift:3: text shows an error code", failures)

    def test_rules_come_from_the_data_file(self):
        self.code('import AVFoundation\nfunc ask() { AVCaptureDevice.requestAccess(for: .video) { _ in } }\n')
        self.assertIn("needs NSCameraUsageDescription", self.failures())
        rules_path = self.app / "resources" / "rules.json"
        rules = json.loads(rules_path.read_text())
        rules["purpose_strings"] = []
        rules_path.write_text(json.dumps(rules))
        self.assertEqual(check(self.app).returncode, 0)
        rules_path.write_text("{}")
        self.assertIn("is not what the factory wrote", self.failures())
        rules_path.unlink()
        self.assertIn("Missing resources/rules.json", self.failures())


if __name__ == "__main__":
    unittest.main()
