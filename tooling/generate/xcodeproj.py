"""Write the Xcode project file for the targets a product selects.

The project uses synchronized folders: a file added on disk joins its target with no project
edit. So the file lists only targets, their folders, and their build settings.

How the pieces fit:

    plan(...)    decides the targets from the selected platform contracts (pure data)
    render(...)  writes those targets as the text of project.pbxproj

Object ids are hashes of readable labels, so the same selection always writes the same file.
"""

import hashlib
import re

# Measure is Release with one compilation condition, MEASURE, so `make perf` runs an optimized
# build that can load a large data set. A Release build cannot compile the code that reads it.
CONFIGURATIONS = ("Debug", "Release", "Measure")
PRODUCT_TYPES = {
    "app": ("com.apple.product-type.application", "wrapper.application", "app"),
    "extension": ("com.apple.product-type.app-extension", "wrapper.app-extension", "appex"),
    "tests": ("com.apple.product-type.bundle.unit-test", "wrapper.cfbundle", "xctest"),
    "ui-tests": ("com.apple.product-type.bundle.ui-testing", "wrapper.cfbundle", "xctest"),
}
# Where an app carries another target's product: the copy phase's name, Xcode's code for the
# destination folder, and a path inside it.
EMBED_WATCH = {"phase": "Embed Watch Content", "folder": 16, "path": "$(CONTENTS_FOLDER_PATH)/Watch", "platform": "ios"}
EMBED_EXTENSION = {"phase": "Embed Foundation Extensions", "folder": 13, "path": "", "platform": None}

# Settings every target inherits. Swift 6 with the main actor as the default keeps a new
# app free of data races without annotations.
PROJECT_SETTINGS = {
    "ALWAYS_SEARCH_USER_PATHS": "NO",
    "CLANG_ENABLE_MODULES": "YES",
    "CLANG_ENABLE_OBJC_ARC": "YES",
    "COPY_PHASE_STRIP": "NO",
    "ENABLE_STRICT_OBJC_MSGSEND": "YES",
    "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
    "LOCALIZATION_PREFERS_STRING_CATALOGS": "YES",
    "SWIFT_APPROACHABLE_CONCURRENCY": "YES",
    "SWIFT_DEFAULT_ACTOR_ISOLATION": "MainActor",
    "SWIFT_VERSION": "6.0",
}
CONFIGURATION_SETTINGS = {
    # A Debug build keeps what it compiled in Xcode's compilation cache, keyed by the inputs and not the folder, so a
    # clean build, a second checkout, or another app with the same files takes it back in place of compiling again.
    # Measured 2026-12-20, Xcode 27.3, an app with every module, Mac, M3 Max: 15.5 s cold, 4.5 s after a clean build,
    # 7.2 s in a new folder. Any expression or function that takes over 200 ms to type-check is a warning: one sort
    # that took 1.9 s on every build hid in the starter until it was measured.
    "Debug": {
        "CLANG_ENABLE_PREFIX_MAPPING": "YES",
        "COMPILATION_CACHE_ENABLE_CACHING": "YES",
        "DEBUG_INFORMATION_FORMAT": "dwarf",
        "ENABLE_TESTABILITY": "YES",
        "GCC_OPTIMIZATION_LEVEL": "0",
        "GCC_PREPROCESSOR_DEFINITIONS": ["DEBUG=1", "$(inherited)"],
        "MTL_ENABLE_DEBUG_INFO": "INCLUDE_SOURCE",
        "ONLY_ACTIVE_ARCH": "YES",
        "OTHER_SWIFT_FLAGS": ["$(inherited)", "-Xfrontend", "-warn-long-expression-type-checking=200",
                              "-Xfrontend", "-warn-long-function-bodies=200"],
        "SWIFT_ENABLE_PREFIX_MAPPING": "YES",
        "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
    },
    "Release": {
        "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym",
        "ENABLE_NS_ASSERTIONS": "NO",
        "MTL_ENABLE_DEBUG_INFO": "NO",
        "SWIFT_COMPILATION_MODE": "wholemodule",
        "VALIDATE_PRODUCT": "YES",
    },
}
CONFIGURATION_SETTINGS["Measure"] = CONFIGURATION_SETTINGS["Release"]
BUNDLE_SETTINGS = {
    "CODE_SIGN_STYLE": "Automatic",
    "CURRENT_PROJECT_VERSION": "1",
    "GENERATE_INFOPLIST_FILE": "YES",
    "MARKETING_VERSION": "1.0",
    "PRODUCT_NAME": "$(TARGET_NAME)",
}
APP_SETTINGS = {
    "ENABLE_PREVIEWS": "YES",
    "SWIFT_EMIT_LOC_STRINGS": "YES",
}
# Settings for a target that the App Store lists: the iPhone, iPad, and Mac app, or a watch-only app.
# The icon is Shared/AppIcon.icon, one Icon Composer file for every platform and appearance.
# The encryption key answers App Store Connect's export question on each upload: the app uses
# only the encryption built into the system, such as HTTPS. docs/release/CHECKLIST.md says when
# that stops being true.
LISTED_SETTINGS = {
    "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
    "INFOPLIST_KEY_ITSAppUsesNonExemptEncryption": "NO",
}
# Added to the app target when the selection includes the platform that needs them.
IPHONE_AND_IPAD_SETTINGS = {
    "INFOPLIST_KEY_UIApplicationSceneManifest_Generation": "YES",
    "INFOPLIST_KEY_UIApplicationSupportsIndirectInputEvents": "YES",
    "INFOPLIST_KEY_UILaunchScreen_Generation": "YES",
    # Every orientation: an app that resizes freely is ready for iPad windows and iPhone Duo.
    "INFOPLIST_KEY_UISupportedInterfaceOrientations":
        "UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight",
    "INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad":
        "UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown "
        "UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight",
}
MAC_SETTINGS = {
    "ENABLE_APP_SANDBOX": "YES",
    "ENABLE_HARDENED_RUNTIME": "YES",
}
# A sandboxed Mac app reaches a device only with the entitlement for it. Each setting writes one, so a product that asks for
# the Info.plist key on the left gets the setting on the right. Xcode 27.3 names both (CoreBuildSystem.xcspec, 2026-12-15).
MAC_DEVICE_ACCESS = {
    "NSMicrophoneUsageDescription": "ENABLE_RESOURCE_ACCESS_AUDIO_INPUT",
    # Without these a sandboxed Mac app finds no camera at all, and the sensor reads "Not on this device" on a MacBook
    # (seen 2026-12-20, macOS 27.4). Reminders share the calendars entitlement in the sandbox. Location is left out:
    # the location sensor reads nothing on Mac yet, and an entitlement the app never uses is one App Review asks about.
    "NSCameraUsageDescription": "ENABLE_RESOURCE_ACCESS_CAMERA",
    "NSPhotoLibraryUsageDescription": "ENABLE_RESOURCE_ACCESS_PHOTO_LIBRARY",
    "NSPhotoLibraryAddUsageDescription": "ENABLE_RESOURCE_ACCESS_PHOTO_LIBRARY",
    "NSContactsUsageDescription": "ENABLE_RESOURCE_ACCESS_CONTACTS",
    "NSCalendarsFullAccessUsageDescription": "ENABLE_RESOURCE_ACCESS_CALENDARS",
    "NSCalendarsWriteOnlyAccessUsageDescription": "ENABLE_RESOURCE_ACCESS_CALENDARS",
    "NSRemindersFullAccessUsageDescription": "ENABLE_RESOURCE_ACCESS_CALENDARS",
    "NSBluetoothAlwaysUsageDescription": "ENABLE_RESOURCE_ACCESS_BLUETOOTH",
}
WATCH_SETTINGS = {
    "INFOPLIST_KEY_WKApplication": "YES",
    "SKIP_INSTALL": "YES",
}
# Lets Xcode add the app group to the team's account when it signs, as Xcode's own new projects do. With a free account,
# `xcodebuild` still got an empty group on 2026-12-16, so the group has to be added once in Xcode's Signing & Capabilities.
SHARED_FOLDER_SETTINGS = {"REGISTER_APP_GROUPS": "YES"}
EXTENSION_SETTINGS = {
    "APPLICATION_EXTENSION_API_ONLY": "YES",
    "SKIP_INSTALL": "YES",
}


def _unique(items):
    return list(dict.fromkeys(items))


def product_file(display_name, fallback):
    """The app's file name, which the Mac menu bar also shows: the product's name with its spaces,
    minus any character a path, a shell, or a build setting would read as something else."""
    kept = "".join(character if character.isalnum() or character in " -_'&." else " " for character in display_name)
    return " ".join(kept.split()).strip(". ") or fallback


def plan(name, display_name, bundle_id, platforms, starter, accent, modules=(), info_plist=(), conditions=(),
         entitlements="", extension_entitlements="", packages=()):
    """Decide the targets for the selected platform contracts and modules.

    Returns {"deployment": {setting: version}, "conditions": [name, ...], "targets": [target, ...]}.
    A target is a dict with name, kind ("app", "extension", "tests", or "ui-tests"), folders, settings, and
    optionally `product` (the built file's name when it differs from the target's), `host` (the
    target a test bundle loads into), `embeds` (products copied into an
    app), `only` (settings for one configuration: {configuration: {setting: value}}), and `info_plist` (a file in one of its folders that adds keys a build setting cannot).

    `info_plist` is the plan's Info.plist keys; a required one with a value becomes a build
    setting of the app. `conditions` are Swift compilation conditions, so starter code can ask `#if SENSORS`.
    `entitlements` is the app target's entitlements file, when it needs one. `extension_entitlements` is each extension's.
    """
    def builds(target):
        return [platform for platform in platforms if platform["build"]["target"] == target]

    def bundle(target, extra):
        sdks = _unique(sdk for platform in builds(target) for sdk in platform["build"]["sdks"])
        families = _unique(platform["device_family"] for platform in builds(target) if platform["device_family"])
        settings = {**BUNDLE_SETTINGS, **APP_SETTINGS,
                    "INFOPLIST_KEY_CFBundleDisplayName": display_name,
                    "SDKROOT": "auto", "SUPPORTED_PLATFORMS": " ".join(sdks), **extra}
        if families:
            settings["TARGETED_DEVICE_FAMILY"] = ",".join(families)
        if accent:
            settings["ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME"] = "AccentColor"
        return dict(sorted(settings.items()))

    def described(kind):
        """The starter's entry for a kind of target, as the fields every target carries."""
        entry = starter["targets"][kind]
        return {"name": name + entry["suffix"], "folders": entry["folders"],
                **({"info_plist": entry["info_plist"]} if "info_plist" in entry else {})}

    targets = []
    has_phone = any("iphoneos" in platform["build"]["sdks"] for platform in builds("app"))
    has_mac = any("macosx" in platform["build"]["sdks"] for platform in builds("app"))
    if builds("app"):
        product = product_file(display_name, name)
        # The module and the executable keep the target's name. `import` then does not change with the
        # product's name, and the file that is signed has a plain name: codesign refuses a Mac app
        # whose executable is named "Wiśniewska & Söhne".
        extra = {"PRODUCT_BUNDLE_IDENTIFIER": bundle_id, "PRODUCT_NAME": product, "PRODUCT_MODULE_NAME": name,
                 "EXECUTABLE_NAME": name, **LISTED_SETTINGS}
        extra.update({f"INFOPLIST_KEY_{item['key']}": item["value"] for item in info_plist
                      if item["required"] and item["value"]})
        if entitlements:
            extra["CODE_SIGN_ENTITLEMENTS"] = entitlements
        if extension_entitlements:
            extra.update(SHARED_FOLDER_SETTINGS)
        if has_phone:
            extra.update(IPHONE_AND_IPAD_SETTINGS)
        if has_mac:
            extra.update(MAC_SETTINGS)
            extra.update({MAC_DEVICE_ACCESS[item["key"]]: "YES" for item in info_plist if item["key"] in MAC_DEVICE_ACCESS})
        targets.append({**described("app"), "kind": "app", "product": product, "embeds": [], "settings": bundle("app", extra)})
    if builds("watch"):
        # A watch app that ships with an iPhone app carries its bundle id as a prefix and names it
        # as its companion. Alone, it is a watch-only app.
        extra = {**WATCH_SETTINGS, "PRODUCT_BUNDLE_IDENTIFIER": bundle_id + ".watchkitapp"}
        extra.update({"INFOPLIST_KEY_WKCompanionAppBundleIdentifier": bundle_id,
                      "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon"} if has_phone
                     else {"INFOPLIST_KEY_WKWatchOnly": "YES", **LISTED_SETTINGS})
        watch = {**described("watch"), "kind": "app", "settings": bundle("watch", extra)}
        if has_phone:
            targets[0]["embeds"].append({"target": watch["name"], **EMBED_WATCH})
        targets.append(watch)
    # A module whose code runs outside the app (a widget, a Live Activity) adds one extension
    # target, built for the same platforms as the app and carried inside it.
    for kind, entry in starter["targets"].items():
        if builds("app") and set(entry.get("modules", ())).intersection(modules):
            extra = {**EXTENSION_SETTINGS, "PRODUCT_BUNDLE_IDENTIFIER": f"{bundle_id}.{kind}"}
            if has_mac:
                extra.update(MAC_SETTINGS)
            if extension_entitlements:
                extra.update(SHARED_FOLDER_SETTINGS, CODE_SIGN_ENTITLEMENTS=extension_entitlements)
            extension = {**described(kind), "kind": "extension", "settings": bundle("app", extra)}
            targets[0]["embeds"].append({"target": extension["name"], **EMBED_EXTENSION})
            targets.append(extension)
    for target in targets:
        sdks = set(target["settings"]["SUPPORTED_PLATFORMS"].split())
        target["packages"] = [package for package in packages if sdks.intersection(package["sdks"])
                              and set(target["folders"]).intersection(package["folders"])]
        if "info_plist" in target:
            target["settings"]["INFOPLIST_FILE"] = target["info_plist"]

    host = targets[0]
    host_file = host.get("product", host["name"])
    targets.append({
        "name": host["name"] + "Tests", "kind": "tests", "folders": [starter["tests"]], "host": host["name"],
        "settings": dict(sorted({
            "BUNDLE_LOADER": "$(TEST_HOST)",
            "CODE_SIGN_STYLE": "Automatic",
            "GENERATE_INFOPLIST_FILE": "YES",
            "PRODUCT_BUNDLE_IDENTIFIER": bundle_id + ".tests",
            "PRODUCT_NAME": "$(TARGET_NAME)",
            "SDKROOT": "auto",
            "SUPPORTED_PLATFORMS": host["settings"]["SUPPORTED_PLATFORMS"],
            "TEST_HOST": f"$(BUILT_PRODUCTS_DIR)/{host_file}.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/{host['name']}",
            **({"TARGETED_DEVICE_FAMILY": host["settings"]["TARGETED_DEVICE_FAMILY"]}
               if "TARGETED_DEVICE_FAMILY" in host["settings"] else {}),
        }.items())),
        # The unit tests reach inside the app with `@testable import`, which needs a build that
        # Release settings do not make. Measure builds the app as Release does and this bundle empty.
        "only": {"Measure": {"EXCLUDED_SOURCE_FILE_NAMES": "*"}},
    })
    # A UI test bundle for each app the person opens: the iPhone, iPad, and Mac app, and the watch app.
    # It starts the app from outside, so it names the app and nothing loads it.
    for app in [target for target in targets if target["kind"] == "app"]:
        targets.append({
            "name": app["name"] + "UITests", "kind": "ui-tests", "folders": [starter["ui_tests"]], "host": app["name"],
            "settings": dict(sorted({
                "CODE_SIGN_STYLE": "Automatic",
                "GENERATE_INFOPLIST_FILE": "YES",
                "PRODUCT_BUNDLE_IDENTIFIER": app["settings"]["PRODUCT_BUNDLE_IDENTIFIER"] + ".uitests",
                "PRODUCT_NAME": "$(TARGET_NAME)",
                "SDKROOT": "auto",
                "SUPPORTED_PLATFORMS": app["settings"]["SUPPORTED_PLATFORMS"],
                # The audit reads pixels, and code that is not optimized took two minutes over what takes a second.
                "SWIFT_OPTIMIZATION_LEVEL": "-O",
                "TEST_TARGET_NAME": app["name"],
                **({"TARGETED_DEVICE_FAMILY": app["settings"]["TARGETED_DEVICE_FAMILY"]}
                   if "TARGETED_DEVICE_FAMILY" in app["settings"] else {}),
            }.items())),
        })
    deployment = {platform["build"]["deployment_setting"]: platform["build"]["deployment_target"]
                  for platform in platforms}
    return {"deployment": dict(sorted(deployment.items())), "conditions": list(conditions),
            "targets": targets, "packages": list(packages)}


# --- Writing the file -------------------------------------------------------------------------

def _id(*label):
    return hashlib.sha256("/".join(label).encode()).hexdigest()[:24].upper()


def _text(value, depth=0):
    """One value in the project file's property-list syntax."""
    pad = "\t" * depth
    if isinstance(value, dict):
        lines = [f"{pad}\t{_text(key)} = {_text(item, depth + 1)};\n" for key, item in value.items()]
        return "{\n" + "".join(lines) + pad + "}"
    if isinstance(value, (list, tuple)):
        return "(\n" + "".join(f"{pad}\t{_text(item, depth + 1)},\n" for item in value) + pad + ")"
    value = str(value)
    if re.fullmatch(r"[A-Za-z0-9_./]+", value):
        return value
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'


class _Objects:
    """The project's objects by id, in the order they were added."""

    def __init__(self):
        self.items = {}

    def add(self, isa, label, **fields):
        identifier = _id(isa, label)
        if identifier in self.items:
            raise ValueError(f"Two project objects are named {isa} {label}")
        self.items[identifier] = (label, {"isa": isa, **fields})
        return identifier

    def configurations(self, label, settings):
        """A build configuration list: `settings` maps a configuration name to its settings."""
        return self.add("XCConfigurationList", label, defaultConfigurationIsVisible=0, defaultConfigurationName="Release",
                        buildConfigurations=[self.add("XCBuildConfiguration", f"{label} {name}", name=name,
                                                      buildSettings=settings[name]) for name in CONFIGURATIONS])


def scheme(project_name, build, storekit):
    """The shared scheme of the app target, for an app whose Run action plays the App Store from a StoreKit file.

    The scheme builds the app and both test bundles, runs the tests, and archives the app, as the scheme Xcode makes alone does.
    `storekit` is the file's path from the project folder. The scheme names it from the project file's own folder, so the path
    starts with `..`.
    """
    host = build["targets"][0]
    tests = [target for target in build["targets"] if target.get("host") == host["name"]]

    def reference(target, product):
        return (f'<BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "{_id("PBXNativeTarget", target["name"])}" '
                f'BuildableName = "{product}" BlueprintName = "{target["name"]}" '
                f'ReferencedContainer = "container:{project_name}.xcodeproj"></BuildableReference>')

    app = reference(host, host.get("product", host["name"]) + ".app")
    entries = [f'<BuildActionEntry buildForTesting = "YES" buildForRunning = "YES" buildForProfiling = "YES" '
               f'buildForArchiving = "YES" buildForAnalyzing = "YES">{app}</BuildActionEntry>']
    testables = []
    for target in tests:
        found = reference(target, target["name"] + ".xctest")
        entries.append(f'<BuildActionEntry buildForTesting = "YES" buildForRunning = "NO" buildForProfiling = "NO" '
                       f'buildForArchiving = "NO" buildForAnalyzing = "NO">{found}</BuildActionEntry>')
        testables.append(f'<TestableReference skipped = "NO">{found}</TestableReference>')
    debugger = ('selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" '
                'selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"')
    lines = [
        '<?xml version="1.0" encoding="UTF-8"?>',
        '<Scheme LastUpgradeVersion = "2600" version = "1.7">',
        '<BuildAction parallelizeBuildables = "YES" buildImplicitDependencies = "YES">',
        "<BuildActionEntries>", *entries, "</BuildActionEntries>", "</BuildAction>",
        f'<TestAction buildConfiguration = "Debug" {debugger} shouldUseLaunchSchemeArgsEnv = "YES">',
        "<Testables>", *testables, "</Testables>", "</TestAction>",
        f'<LaunchAction buildConfiguration = "Debug" {debugger} launchStyle = "0" useCustomWorkingDirectory = "NO" '
        'ignoresPersistentStateOnLaunch = "NO" debugDocumentVersioning = "YES" debugServiceExtension = "internal" '
        'allowLocationSimulation = "YES">',
        f'<BuildableProductRunnable runnableDebuggingMode = "0">{app}</BuildableProductRunnable>',
        f'<StoreKitConfigurationFileReference identifier = "../{storekit}"></StoreKitConfigurationFileReference>',
        "</LaunchAction>",
        f'<ProfileAction buildConfiguration = "Release" shouldUseLaunchSchemeArgsEnv = "YES" savedToolIdentifier = "" '
        f'useCustomWorkingDirectory = "NO" debugDocumentVersioning = "YES"><BuildableProductRunnable runnableDebuggingMode = "0">'
        f'{app}</BuildableProductRunnable></ProfileAction>',
        '<AnalyzeAction buildConfiguration = "Debug"></AnalyzeAction>',
        '<ArchiveAction buildConfiguration = "Release" revealArchiveInOrganizer = "YES"></ArchiveAction>',
        "</Scheme>",
    ]
    return "\n".join(lines) + "\n"


def render(project_name, build):
    """The text of project.pbxproj for a build plan from `plan`."""
    objects = _Objects()
    project = _id("PBXProject", project_name)
    folders, products, target_ids = {}, {}, {}

    def folder(path):
        if path not in folders:
            folders[path] = objects.add("PBXFileSystemSynchronizedRootGroup", path, path=path, sourceTree="<group>")
        return folders[path]

    def depend_on(owner, name, **filters):
        proxy = objects.add("PBXContainerItemProxy", f"{owner} to {name}", containerPortal=project, proxyType=1,
                            remoteGlobalIDString=target_ids[name], remoteInfo=name)
        return objects.add("PBXTargetDependency", f"{owner} to {name}", target=target_ids[name], targetProxy=proxy,
                           **filters)

    def phase(isa, owner, files=(), **fields):
        return objects.add(isa, owner, buildActionMask=2147483647, files=list(files),
                           runOnlyForDeploymentPostprocessing=0, **fields)

    package_refs = [objects.add("XCLocalSwiftPackageReference", package["path"], relativePath=package["path"])
                    for package in build.get("packages", ())]
    kinds = {target["name"]: target["kind"] for target in build["targets"]}
    exceptions = {}
    for target in build["targets"]:
        target_ids[target["name"]] = _id("PBXNativeTarget", target["name"])
    # A target that others depend on is written first so its product exists when they refer to it.
    for target in sorted(build["targets"], key=lambda item: (bool(item.get("embeds")), item["kind"] in ("tests", "ui-tests"))):
        name = target["name"]
        product_type, file_type, extension = PRODUCT_TYPES[target["kind"]]
        products[name] = objects.add("PBXFileReference", f"{name}.{extension}", explicitFileType=file_type,
                                     includeInIndex=0, path=f"{target.get('product', name)}.{extension}", sourceTree="BUILT_PRODUCTS_DIR")
        package_products, frameworks = [], []
        sdks = set(target["settings"]["SUPPORTED_PLATFORMS"].split())
        for package in target.get("packages", ()):
            product_name = package["product"]
            label = f"{package['id']} in {name}"
            product_ref = objects.add("XCSwiftPackageProductDependency", label, productName=product_name)
            package_products.append(product_ref)
            supported = sdks.intersection(package["sdks"])
            sdk_platform = {"iphoneos": "ios", "iphonesimulator": "ios", "macosx": "macos",
                            "watchos": "watchos", "watchsimulator": "watchos"}
            filters = {"platformFilters": sorted({sdk_platform[sdk] for sdk in supported})} if supported != sdks else {}
            frameworks.append(objects.add("PBXBuildFile", label, productRef=product_ref, **filters))
        phases = [phase("PBXSourcesBuildPhase", name), phase("PBXFrameworksBuildPhase", name, frameworks),
                  phase("PBXResourcesBuildPhase", name)]
        dependencies = []
        if "host" in target:
            dependencies.append(depend_on(name, target["host"]))
        copies = {}
        for embed in target.get("embeds", ()):
            # A product with a platform rides inside that platform's build only: a Mac build of
            # the app skips the watch app.
            carried, filters = embed["target"], {"platformFilter": embed["platform"]} if embed["platform"] else {}
            extension = PRODUCT_TYPES[kinds[carried]][2]
            dependencies.append(depend_on(name, carried, **filters))
            copied = objects.add("PBXBuildFile", f"{carried}.{extension} in {name}", fileRef=products[carried],
                                 settings={"ATTRIBUTES": ["RemoveHeadersOnCopy"]}, **filters)
            # Every extension rides in one copy phase, so a second extension adds a file to it.
            copies.setdefault(embed["phase"], (embed, []))[1].append(copied)
        for label, (embed, files) in copies.items():
            phases.append(phase("PBXCopyFilesBuildPhase", f"{name} {label}", files=files, name=label,
                                dstSubfolderSpec=embed["folder"], dstPath=embed["path"]))
        if "info_plist" in target:
            # A synchronized folder puts every file it holds in the target. The Info.plist is
            # read by a build setting instead, so the folder leaves it out.
            path, _, file_name = target["info_plist"].rpartition("/")
            exceptions.setdefault(path, []).append(objects.add(
                "PBXFileSystemSynchronizedBuildFileExceptionSet", f"{file_name} of {name}",
                membershipExceptions=[file_name], target=target_ids[name]))
        identifier = objects.add(
            "PBXNativeTarget", name, name=name, productName=name, productType=product_type,
            productReference=products[name], buildPhases=phases, buildRules=[], dependencies=dependencies,
            fileSystemSynchronizedGroups=[folder(path) for path in target["folders"]], packageProductDependencies=package_products,
            buildConfigurationList=objects.configurations(
                f"target {name}", {c: {**target["settings"], **target.get("only", {}).get(c, {})} for c in CONFIGURATIONS}))
        assert identifier == target_ids[name]

    for path, sets in exceptions.items():
        objects.items[folders[path]][1]["exceptions"] = sets
    product_group = objects.add("PBXGroup", "Products", name="Products", sourceTree="<group>",
                                children=[products[target["name"]] for target in build["targets"]])
    main_group = objects.add("PBXGroup", "main", sourceTree="<group>", children=[*folders.values(), product_group])
    conditions = {"Debug": ["DEBUG", *build["conditions"]], "Release": build["conditions"], "Measure": ["MEASURE", *build["conditions"]]}
    project_settings = {name: dict(sorted({
        **PROJECT_SETTINGS, **build["deployment"], **CONFIGURATION_SETTINGS[name],
        **({"SWIFT_ACTIVE_COMPILATION_CONDITIONS": " ".join([*conditions[name], "$(inherited)"])} if conditions[name] else {}),
    }.items())) for name in CONFIGURATIONS}
    attributes = {target_ids[target["name"]]: {"CreatedOnToolsVersion": "26.0",
                                               **({"TestTargetID": target_ids[target["host"]]} if "host" in target else {})}
                  for target in build["targets"]}
    objects.items[project] = (project_name, {
        "isa": "PBXProject",
        "attributes": {"BuildIndependentTargetsInParallel": 1, "LastSwiftUpdateCheck": 2600, "LastUpgradeCheck": 2600,
                       "TargetAttributes": attributes},
        "buildConfigurationList": objects.configurations(f"project {project_name}", project_settings),
        "developmentRegion": "en", "hasScannedForEncodings": 0, "knownRegions": ["en", "Base"],
        "mainGroup": main_group, "minimizedProjectReferenceProxies": 1, "preferredProjectObjectVersion": 77,
        "productRefGroup": product_group, "projectDirPath": "", "projectRoot": "",
        "targets": [target_ids[target["name"]] for target in build["targets"]],
        **({"packageReferences": package_refs} if package_refs else {}),
    })

    lines = ["// !$*UTF8*$!", "{", "\tarchiveVersion = 1;", "\tclasses = {", "\t};", "\tobjectVersion = 77;", "\tobjects = {"]
    for identifier, (label, fields) in sorted(objects.items.items(), key=lambda item: (item[1][1]["isa"], item[1][0])):
        lines.append(f"\t\t{identifier} /* {label} */ = {_text(fields, 2)};")
    lines += ["\t};", f"\trootObject = {project};", "}", ""]
    return "\n".join(lines)
