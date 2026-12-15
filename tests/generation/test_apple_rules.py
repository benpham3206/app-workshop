"""Apple's guidance as checks: the rule catalog, the SDK deprecation tool, and what `make check` prints.

Each rule in `config/capabilities/apple-rules.json` carries code it must report and code it
must pass, and the loader runs both. These tests break a rule on purpose to show the loader
notices, read a small Swift interface the way `tooling/apple_sdk.py` reads the SDK, and run
`make check` in a generated app that holds code Apple advises against.
"""

import contextlib
import copy
import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tooling"))
import apple_sdk  # noqa: E402
import readiness  # noqa: E402
import scaffold  # noqa: E402
from errors import ScaffoldError  # noqa: E402
from validate import contracts  # noqa: E402

EXAMPLE = ROOT / "examples" / "neutral-preview" / "product.json"
# The rules read from Apple's camera, AR, and Foundation Models pages on 2026-12-14.
CAMERA_AR_AND_MODELS = {
    "camera-purpose", "ar-supported", "scene-depth-supported", "scene-reconstruction-supported",
    "object-capture-supported", "splat-gpu-family", "splat-thermal-state", "splat-rendering-changed",
    "pcc-entitlement", "model-availability", "hands-purpose", "world-sensing-purpose", "arkit-full-space",
    "main-camera-entitlement", "headphone-motion-purpose",
}


def check(project, *arguments):
    argv = ["--project", str(project), *map(str, arguments)]
    stdout, stderr = io.StringIO(), io.StringIO()
    with contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
        code = readiness.main(argv)
    return subprocess.CompletedProcess([sys.executable, str(project / "tools" / "readiness.py"), *argv],
                                       code, stdout.getvalue(), stderr.getvalue())


# A small module in the SDK's own format. Each declaration is one case `derive` must decide.
INTERFACE = '''
@available(iOS 13.0, *)
extension SwiftUICore::View {
  @available(iOS, introduced: 13.0, deprecated: 100000.0, renamed: "foregroundStyle(_:)")
  @inlinable nonisolated public func tinted(_ color: SwiftUICore::Color?) -> some SwiftUICore::View {
        return environment(\\.tint, color)
    }

  @available(iOS, introduced: 13.0, deprecated: 16.0, message: "Use newer(_:) instead.")
  nonisolated public func dated(_ value: Swift::Int) -> some SwiftUICore::View
  @available(*, deprecated, message: "Use other() instead.")
  public func always() -> some SwiftUICore::View
  @available(iOS, introduced: 13.0, deprecated: 100000.0, message: "Use mask(alignment:_:) instead.")
  public func mixed<Mask>(_ mask: Mask) -> some SwiftUICore::View where Mask : SwiftUICore::View
  @available(iOS 15.0, *)
  nonisolated(nonsending) public func mixed<Mask>(alignment: SwiftUICore::Alignment = .center, @SwiftUICore::ViewBuilder _ mask: () -> Mask) -> some SwiftUICore::View where Mask : SwiftUICore::View
  @available(iOS, introduced: 14.0, deprecated: 100000.0, message: "Use the two-parameter closure.")
  public func changed<V>(of value: V, perform action: @escaping (_ newValue: V) -> Swift::Void) -> some SwiftUICore::View
  @available(iOS 17.0, *)
  public func changed<V>(of value: V, initial: Swift::Bool = false, _ action: @escaping () -> Swift::Void) -> some SwiftUICore::View
  @available(iOS, introduced: 13.0, deprecated: 100000.0, message: "Use clipShape instead.")
  public func rounded(_ radius: CoreFoundation::CGFloat) -> some SwiftUICore::View
}
@available(anyAppleOS, deprecated: 100000.0, message: "Use NewStack instead.")
public struct OldStack<Content> : SwiftUICore::View where Content : SwiftUICore::View {
  public init(@SwiftUICore::ViewBuilder content: () -> Content)
  public func styled() -> some SwiftUICore::View
  public var body: some SwiftUICore::View {
    get
  }
}
@available(iOS, introduced: 13.0, deprecated: 100000.0, message: "Use NewStack instead.")
extension SwiftUI::OldStack {
  public func extended() -> some SwiftUICore::View
}
@available(iOS, unavailable)
public struct Elsewhere {
}
public struct Kept {
  @available(iOS, introduced: 13.0, deprecated: 100000.0, message: "Use fresh instead.")
  public var stale: Swift::Int {
    get
  }
}
'''
CHARTS = '''
extension Charts::ChartContent {
  public func rounded(_ radius: CoreFoundation::CGFloat) -> some Charts::ChartContent
}
'''


def derived(*modules):
    found = [(module, "iOS") + item for module, text in modules for item in apple_sdk.declarations(text, "iOS")]
    return {rule["id"]: rule for rule in apple_sdk.derive(found, {"SwiftUI": {"TipKit"}})}


class RulesProveThemselves(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.catalog = contracts.load()

    def broken(self, change):
        """Return the loader's complaint after `change` edits a copy of the rules."""
        rules, deprecations = copy.deepcopy(self.catalog.apple_rules), copy.deepcopy(self.catalog.deprecations)
        change(rules["rules"], deprecations["rules"])
        with self.assertRaises(ScaffoldError) as caught:
            contracts._check_apple(rules, deprecations)
        return str(caught.exception)

    def rule(self, rules, name):
        return next(rule for rule in rules if rule["id"] == name)

    def test_a_rule_that_stops_reporting_its_bad_code_is_refused(self):
        for rule in self.catalog.apple_rules["rules"]:
            with self.subTest(rule=rule["id"]):
                said = self.broken(lambda rules, _, rule=rule: self.rule(rules, rule["id"]).update(pattern="never-in-any-code"))
                self.assertIn(f"{rule['id']} does not report its own bad example", said)

    def test_a_rule_that_reports_good_code_is_refused(self):
        said = self.broken(lambda rules, _: self.rule(rules, "text-style").update(pattern=r"\.system\(|systemFont|fixedSize"))
        self.assertIn("text-style reports its own good example", said)
        said = self.broken(lambda rules, _: self.rule(rules, "reduce-motion").pop("without"))
        self.assertIn("reduce-motion reports its own good example", said)
        said = self.broken(lambda rules, _: self.rule(rules, "permission-in-context").pop("with"))
        self.assertIn("permission-in-context reports its own good example", said)
        said = self.broken(lambda rules, _: self.rule(rules, "watch-progress").pop("where"))
        self.assertIn("watch-progress reports its own good example", said)

    def test_two_rules_cannot_share_a_name(self):
        said = self.broken(lambda rules, old: rules[0].update(id=old[0]["id"]))
        self.assertIn(f"two rules are named {self.catalog.deprecations['rules'][0]['id']}", said)

    def test_a_deprecation_rule_must_report_its_call_and_nothing_else(self):
        said = self.broken(lambda _, old: old[0].update(pattern="never-in-any-code"))
        self.assertIn("does not report its own example", said)
        said = self.broken(lambda _, old: self.rule(old, "func-cornerRadius").update(imports=["SwiftUI", "Charts"]))
        self.assertIn("func-cornerRadius applies to and is excused by the same import", said)

    def test_the_camera_ar_and_model_rules_are_in_the_catalog(self):
        names = {rule["id"] for rule in self.catalog.apple_rules["rules"]}
        self.assertLessEqual(CAMERA_AR_AND_MODELS, names)

    def test_a_rule_answered_in_another_file_proves_the_answer_counts(self):
        answered = [rule for rule in self.catalog.apple_rules["rules"] if "without_in_app" in rule]
        self.assertGreaterEqual({rule["id"] for rule in answered}, CAMERA_AR_AND_MODELS)
        for rule in answered:
            with self.subTest(rule=rule["id"]):
                said = self.broken(lambda rules, _, rule=rule: self.rule(rules, rule["id"]).update(good_in_app=["let unrelated = 1"]))
                self.assertIn(f"{rule['id']} still reports its bad example when another file holds", said)

    def test_a_good_line_without_its_guard_is_reported(self):
        """The guard is what lets each of these lines pass. Take it out and the same code is reported."""
        rules = self.catalog.apple_rules["rules"]
        for name, guard in (("ar-supported", "if ARWorldTrackingConfiguration.isSupported "),
                            ("scene-depth-supported", "    guard ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) else { return }\n"),
                            ("object-capture-supported", "guard PhotogrammetrySession.isSupported else { return }\n")):
            with self.subTest(rule=name):
                guarded = next(example for example in self.rule(rules, name)["good"] if guard in example)
                ids = {found[1] for found in readiness.apple_source(guarded, rules)}
                self.assertNotIn(name, ids)
                ids = {found[1] for found in readiness.apple_source(guarded.replace(guard, ""), rules)}
                self.assertIn(name, ids)

    def test_every_rule_quotes_an_apple_page_with_the_day_it_was_read(self):
        for rule in self.catalog.apple_rules["rules"]:
            self.assertTrue(rule["source"]["url"].startswith("https://developer.apple.com/"), rule["id"])
            self.assertRegex(rule["source"]["checked"], r"^\d{4}-\d{2}-\d{2}$")
            self.assertGreater(len(rule["apple"]), 20, rule["id"])

    def test_the_rules_reach_every_generated_app(self):
        with tempfile.TemporaryDirectory() as directory:
            app = Path(directory) / "app"
            self.assertEqual(scaffold.main(["generate", "--config", str(EXAMPLE), "--output", str(app), "--starter", "apple"]), 0)
            held = json.loads((app / "resources" / "rules.json").read_text())
            self.assertEqual(held["apple"], self.catalog.apple_rules["rules"])
            self.assertEqual(held["deprecations"]["rules"], self.catalog.deprecations["rules"])
            self.assertEqual(held["deprecations"]["xcode"], self.catalog.deprecations["xcode"])


class ReadingTheSDK(unittest.TestCase):
    """`tooling/apple_sdk.py` on a small interface. No Xcode needed."""

    def setUp(self):
        self.rules = derived(("SwiftUICore", INTERFACE))

    def test_a_name_deprecated_in_every_form_without_a_warning_gets_a_rule(self):
        rule = self.rules["func-tinted"]
        self.assertEqual(rule["instead"], "Use foregroundStyle(_:) instead.")
        self.assertEqual(rule["imports"], ["SwiftUI", "TipKit"], "TipKit carries SwiftUI's names along")
        self.assertRegex("view.tinted(.red)", rule["pattern"])
        self.assertIn("type-OldStack", self.rules, "anyAppleOS speaks for every Apple system")

    def test_a_deprecation_the_compiler_reports_is_left_to_the_compiler(self):
        self.assertNotIn("func-dated", self.rules, "deprecated in 16.0: a build says so")
        self.assertNotIn("func-always", self.rules, "deprecated with no version: every build says so")

    def test_a_name_with_a_current_form_gets_a_rule_only_for_the_old_label(self):
        self.assertNotIn("func-mixed", self.rules, "mixed(alignment:_:) is current")
        self.assertNotIn("func-changed", self.rules)
        self.assertNotIn("func-changed-of", self.rules, "the current form takes of: too")
        rule = self.rules["func-changed-perform"]
        self.assertRegex("view.changed(of: count, perform: { _ in })", rule["pattern"])
        self.assertRegex("view.changed(of: items.filter({ $0.done }), perform: save)", rule["pattern"])
        self.assertNotRegex("view.changed(of: count) { }", rule["pattern"])
        self.assertNotRegex("view.changed(of: count, initial: true) { }", rule["pattern"])

    def test_the_members_of_a_deprecated_type_fall_with_it(self):
        for name in ("func-styled", "func-extended", "init-OldStack-content", "var-body"):
            self.assertNotIn(name, self.rules)
        self.assertIn("var-stale", self.rules, "a deprecated member of a current type gets its own rule")
        self.assertNotIn("type-Elsewhere", self.rules, "unavailable on this system is not deprecated")

    def test_an_inlinable_body_does_not_end_its_extension(self):
        """The SDK prints an inlinable body with its source indentation, so its closing brace sits deeper than its opening line."""
        self.assertIn("func-rounded", self.rules, "the declarations after tinted's body are still read")
        found = list(apple_sdk.declarations(INTERFACE, "iOS"))
        self.assertEqual({item[1] for item in found if item[2] == "rounded"}, {"View"})

    def test_a_module_that_keeps_the_name_excuses_its_files(self):
        rules = derived(("SwiftUICore", INTERFACE), ("Charts", CHARTS))
        self.assertEqual(rules["func-rounded"]["unless"], ["Charts"])
        self.assertNotIn("Charts", rules["func-rounded"]["imports"])
        rules = derived(("SwiftUICore", INTERFACE), ("Foundation", CHARTS.replace("Charts::", "Foundation::")))
        self.assertNotIn("func-rounded", rules, "every file has Foundation's names, so no file is safe to judge")

    def test_a_module_with_an_objective_c_half_gives_no_rules(self):
        rules = derived(("StoreKit", INTERFACE))
        self.assertEqual(rules, {})

    @unittest.skipUnless(os.environ.get("APP_WORKSHOP_XCODE") == "1", "set APP_WORKSHOP_XCODE=1 to read the installed Xcode SDK")
    def test_the_committed_rules_are_what_the_installed_sdk_says(self):
        """Run `make apple-deprecations` after an Xcode update, read the diff, and commit it."""
        held, fresh = json.loads(apple_sdk.OUTPUT.read_text()), apple_sdk.build()
        self.assertEqual({**held, "xcode": None}, {**fresh, "xcode": None}, f"{fresh['xcode']} states other rules")

    def test_an_xcode_with_the_same_rules_passes_and_a_changed_rule_does_not(self):
        held = json.loads(apple_sdk.OUTPUT.read_text())
        newer = {**held, "xcode": "Xcode 99.0 Build version 99A1"}
        for fresh, status, said in (
                (held, 0, f"{len(held['rules'])} rules match {held['xcode']}\n"),
                (newer, 0, f"{len(held['rules'])} rules match {newer['xcode']}. They were read from {held['xcode']}\n"),
                ({**newer, "rules": held["rules"][1:]}, 1, f"  - {held['rules'][0]['id']}\n")):
            with self.subTest(xcode=fresh["xcode"], status=status), mock.patch.object(apple_sdk, "build", return_value=fresh), \
                    contextlib.redirect_stdout(io.StringIO()) as printed:
                self.assertEqual(apple_sdk.main(["--check"]), status)
                self.assertIn(said, printed.getvalue())


class AppleRulesInAnApp(unittest.TestCase):
    """`make check` in a generated app that holds code Apple advises against."""

    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.app = Path(self.directory.name) / "app"
        self.assertEqual(scaffold.main(["generate", "--config", str(EXAMPLE), "--output", str(self.app), "--starter", "apple"]), 0)
        self.assertEqual(check(self.app).returncode, 0, check(self.app).stdout)

    def code(self, text, folder="App"):
        (self.app / folder / "Added.swift").write_text(text)

    def failures(self):
        result = check(self.app)
        self.assertEqual(result.returncode, 2, result.stdout)
        return result.stdout

    def test_each_finding_names_the_line_the_fix_and_the_rule(self):
        self.code("import SwiftUI\nstruct Old: View {\n    var body: some View {\n"
                  "        NavigationView { Text(\"Hi\").foregroundColor(.red).font(.system(size: 12)) }\n    }\n}\n")
        out = self.failures()
        self.assertIn("App/Added.swift:4: NavigationView is deprecated, and no build reports it. "
                      "use NavigationStack or NavigationSplitView instead [type-NavigationView]", out)
        self.assertIn("App/Added.swift:4: foregroundColor() is deprecated, and no build reports it. "
                      "Use foregroundStyle(_:) instead. [func-foregroundColor]", out)
        self.assertIn("App/Added.swift:4: code sets a font size that ignores the text size people chose. "
                      "Use a text style", out)
        self.assertIn("[text-style]", out)
        self.assertIn("`python3 tools/readiness.py --explain <id>` prints Apple's sentence", out)
        self.assertEqual(out.count(readiness.APPLE_FOOTER), 1)

    def test_explain_gives_apples_sentence_its_page_and_passing_code(self):
        said = check(self.app, "--explain", "text-style")
        self.assertEqual(said.returncode, 0)
        self.assertIn('Apple says: "Using text styles with the system fonts also ensures support for Dynamic Type', said.stdout)
        self.assertIn("https://developer.apple.com/design/human-interface-guidelines/typography", said.stdout)
        self.assertIn("Passes:\n    Text(total).font(.body)", said.stdout)
        self.assertIn("end it with `// allow text-style: <why>`", said.stdout)
        said = check(self.app, "--explain", "func-cornerRadius")
        self.assertIn("so no build reports it", said.stdout)
        self.assertIn("and not Charts, which still declares a current cornerRadius", said.stdout)
        said = check(self.app, "--explain", "no-such-rule")
        self.assertEqual(said.returncode, 2)
        self.assertIn("No rule is named no-such-rule", said.stdout)

    def test_a_line_that_names_the_rule_and_says_why_passes(self):
        line = "let brand = Color(red: 0.1, green: 0.2, blue: 0.3)"
        self.code(f"import SwiftUI\n{line} // allow adaptive-color: the color of a printed label, the same in every appearance\n")
        self.assertEqual(check(self.app).returncode, 0, check(self.app).stdout)
        self.code(f"import SwiftUI\n{line} // allow adaptive-color: ok\n")
        self.assertIn("[adaptive-color]", self.failures(), "a reason shorter than 12 characters is no reason")
        self.code(f"import SwiftUI\n{line} // allow text-style: this names a different rule\n")
        self.assertIn("[adaptive-color]", self.failures(), "a reason for one rule does not excuse another")
        self.code(f"import SwiftUI\n{line} // allow text-style, adaptive-color: a swatch that shows the exact value\n")
        self.assertEqual(check(self.app).returncode, 0, check(self.app).stdout)

    def test_a_name_in_a_string_a_comment_or_a_debug_block_is_not_code(self):
        self.code('import SwiftUI\nlet title = Text("NavigationView and .foregroundColor(.red)")\n'
                  '// NavigationView is gone\nlet note = """\n    Task.detached { }\n    """\n'
                  'let done = true // was .cornerRadius(4)\n'
                  '#if DEBUG\nlet probe = Color(red: 1, green: 0, blue: 0)\n#endif\n')
        self.assertEqual(check(self.app).returncode, 0, check(self.app).stdout)

    def test_a_deprecation_rule_reads_the_files_imports(self):
        call = "func shape(_ mark: some Any) { _ = mark.cornerRadius(4) }\n"
        self.code("import SwiftUI\n" + call)
        self.assertIn("[func-cornerRadius]", self.failures())
        self.code("import SwiftUI\nimport Charts\n" + call)
        self.assertEqual(check(self.app).returncode, 0, "Charts still declares cornerRadius, so the file is not judged")
        self.code("import Foundation\n" + call)
        self.assertEqual(check(self.app).returncode, 0, "without SwiftUI the name is the app's own")
        self.code("@preconcurrency import SwiftUI\n" + call)
        self.assertIn("[func-cornerRadius]", self.failures())

    def test_a_rule_can_depend_on_the_rest_of_the_file(self):
        ask = "func ask() async { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) }\n"
        self.code("import UserNotifications\n" + ask)
        self.assertEqual(check(self.app).returncode, 0, "asking from a feature is the supported way")
        self.code("import SwiftUI\nimport UserNotifications\n@main\nstruct Second: App { var body: some Scene { WindowGroup { EmptyView() } } }\n" + ask)
        self.assertIn("App/Added.swift:5: code asks for a permission in the file that starts the app", self.failures())
        loop = "struct Pulse: View {\n    @State var on = false\n    var body: some View { Circle().animation(.default.repeatForever(), value: on) }\n}\n"
        self.code("import SwiftUI\n" + loop)
        self.assertIn("App/Added.swift:4: code repeats an animation without reading the Reduce Motion setting", self.failures())
        self.code("import SwiftUI\n" + loop.replace("@State var on", "@Environment(\\.accessibilityReduceMotion) var still\n    @State var on"))
        self.assertEqual(check(self.app).returncode, 0, check(self.app).stdout)

    def test_the_watch_rule_applies_only_where_a_watch_app_builds_the_line(self):
        spinner = "import SwiftUI\nstruct Waiting: View { var body: some View { ProgressView() } }\n"
        self.code(spinner)
        self.assertEqual(check(self.app).returncode, 0, "the App folder is the iPhone, iPad, and Mac app")
        self.code(spinner, folder="Shared")
        self.assertIn("Shared/Added.swift:2: code shows a spinner with no end on Apple Watch", self.failures())
        self.code("import SwiftUI\n#if !os(watchOS)\nstruct Waiting: View { var body: some View { ProgressView() } }\n#endif\n", folder="Shared")
        self.assertEqual(check(self.app).returncode, 0, check(self.app).stdout)
        self.code("import SwiftUI\n#if os(iOS)\nlet a = 1\n#else\nstruct Waiting: View { var body: some View { ProgressView() } }\n#endif\n",
                  folder="Shared")
        self.assertIn("Shared/Added.swift:5:", self.failures(), "the #else of an iOS block is where the watch app builds")
        self.code("import SwiftUI\n#if os(iOS)\nlet a = 1\n#else\nlet b = Color(red: 1, green: 0, blue: 0)\n#endif\n", folder="Shared")
        self.assertIn("Shared/Added.swift:5:", self.failures(), "only the #else of a DEBUG block is debug code")
        (self.app / "Shared" / "Added.swift").unlink()
        self.code(spinner, folder="Watch")
        self.assertIn("Watch/Added.swift:2: code shows a spinner with no end on Apple Watch", self.failures())

    def set_key(self, key, value):
        project = self.app / "App.xcodeproj" / "project.pbxproj"
        anchor = "INFOPLIST_KEY_UILaunchScreen_Generation = YES;"
        project.write_text(project.read_text().replace(anchor, f"{anchor}\n\t\t\t\tINFOPLIST_KEY_{key} = {value};", 1))

    def test_a_purpose_string_or_an_entitlement_in_the_project_answers_a_rule(self):
        self.code("import ARKit\nlet session = ARSession()\n")
        self.assertIn("App/Added.swift:2: code runs ARKit, which uses the camera, and no Info.plist", self.failures())
        self.set_key("NSCameraUsageDescription", '"Places furniture in your room."')
        self.assertEqual(check(self.app).returncode, 0, check(self.app).stdout)
        self.code("import CoreMotion\nlet heading = CMHeadphoneMotionManager()\n")
        self.assertIn("[headphone-motion-purpose]", self.failures())
        self.set_key("NSMotionUsageDescription", '""')
        self.assertIn("[headphone-motion-purpose]", self.failures(), "an empty purpose string is no purpose string")
        self.set_key("NSMotionUsageDescription", '"Turns the sound with your head."')
        self.assertEqual(check(self.app).returncode, 0, check(self.app).stdout)
        self.code("import FoundationModels\nlet cloud = PrivateCloudComputeLanguageModel()\n")
        self.assertIn("[pcc-entitlement]", self.failures())
        (self.app / "App" / "Added.entitlements").write_text(
            '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0">\n<dict>\n'
            "\t<key>com.apple.developer.private-cloud-compute</key>\n\t<true/>\n</dict>\n</plist>\n")
        self.assertEqual(check(self.app).returncode, 0, check(self.app).stdout)

    def test_a_support_check_in_another_file_answers_a_rule(self):
        self.set_key("NSCameraUsageDescription", '"Places furniture in your room."')
        self.code("import ARKit\nfunc start(_ session: ARSession) { session.run(ARWorldTrackingConfiguration()) }\n")
        self.assertIn("App/Added.swift:2: code starts an AR session without checking", self.failures())
        (self.app / "App" / "Offer.swift").write_text(
            "import ARKit\nimport SwiftUI\nstruct Offer: View {\n"
            "    var body: some View { if ARWorldTrackingConfiguration.isSupported { Button(\"Place\") {} } }\n}\n")
        self.assertEqual(check(self.app).returncode, 0, check(self.app).stdout)
        (self.app / "App" / "Offer.swift").unlink()
        self.set_key("UIRequiredDeviceCapabilities", "arkit")
        self.assertEqual(check(self.app).returncode, 0, "an app that needs AR to work lists arkit and runs only where it can")
        self.code("import RealityKit\nfunc show(_ entity: Entity, _ splats: GaussianSplatResource) { "
                  "entity.components.set(GaussianSplatComponent(splats)) }\n")
        reported = {line.rsplit("[", 1)[-1].rstrip("]") for line in self.failures().splitlines() if "App/Added.swift:2:" in line}
        self.assertEqual(reported, {"splat-gpu-family", "splat-thermal-state", "splat-rendering-changed"})
        (self.app / "App" / "Load.swift").write_text(
            "import Metal\nimport RealityKit\n"
            "let canShowSplats = MTLCreateSystemDefaultDevice()?.supportsFamily(.apple7) == true\n"
            "func watch(_ content: RealityViewContent) {\n"
            "    _ = content.subscribe(to: GaussianSplatEvents.RenderingChanged.self) { _ in }\n"
            "    _ = NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, "
            "object: nil, queue: .main) { _ in }\n}\n")
        self.assertEqual(check(self.app).returncode, 0, check(self.app).stdout)

    def test_explain_names_what_another_file_can_hold(self):
        said = check(self.app, "--explain", "pcc-entitlement")
        self.assertEqual(said.returncode, 0)
        self.assertIn("Passes when another file of the app holds:\n    <key>com.apple.developer.private-cloud-compute</key>", said.stdout)

    def test_a_project_setting_is_held_to_apples_rules(self):
        project = self.app / "App.xcodeproj" / "project.pbxproj"
        original = project.read_text()
        project.write_text(original.replace("INFOPLIST_KEY_UILaunchScreen_Generation = YES;",
                                            "INFOPLIST_KEY_UILaunchScreen_Generation = YES;\n\t\t\t\tINFOPLIST_KEY_UIRequiresFullScreen = YES;", 1))
        out = self.failures()
        self.assertIn("App.xcodeproj/project.pbxproj:", out)
        self.assertIn("the project opts the app out of resizing with a key Apple deprecated", out)
        self.assertIn("[resizable]", out)


if __name__ == "__main__":
    unittest.main()
