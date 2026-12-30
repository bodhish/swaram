#!/usr/bin/env python3
"""Offline checks for Swaram's Xcode project. Python 3.9+, no package checkout needed.

Pass --archive PATH.xcarchive on macOS to check a device build as well.
The symbol scan flags known imports for review. It cannot establish why an API
was used, verify App Store eligibility, or replace Xcode's Validate App step.
"""
import argparse
import hashlib
import json
import plistlib
import re
import struct
import subprocess
import sys
import zlib
from pathlib import Path
from xml.etree import ElementTree

ROOT = Path(__file__).resolve().parents[1]
PROJECT = ROOT / "Swaram.xcodeproj"
APP = ROOT / "App"
ASSETS = APP / "Assets.xcassets"
PACKAGE = "https://github.com/cayde-6/TinyASRSwift.git"
REVISION = "706a0c8591e524e80a542babc6b07658ccfcd8cb"
MODELS = {
    "ta-te-kn-ml.tzf": "f00f25e36f8c93b2fa5dc013551082da6084efc23154eab9f60aaf35500659e4",
    "silero_vad.onnx": "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31",
}
LANGUAGES = ("en", "ml")
PRIVACY_BUNDLE = "TinyASRPrivacy.bundle"
PRIVACY_ID = "in.bodhish.Swaram.TinyASRPrivacy"
APP_REASONS = {
    "FileTimestamp": {"C617.1", "3B52.1"},
    "DiskSpace": {"E174.1", "85F4.1"},
    "UserDefaults": {"CA92.1"},
}


def check(condition, message):
    if not condition:
        raise ValueError(message)


def plist(path):
    return plistlib.loads(path.read_bytes())


def openstep(path):
    """Read the OpenStep plist subset Xcode writes here, including localized strings."""
    raw = path.read_bytes()
    if raw.startswith((b"bplist", b"<?xml")):
        return plistlib.loads(raw)
    if sys.platform == "darwin":
        output = subprocess.check_output(["/usr/bin/plutil", "-convert", "json", "-o", "-", path])
        return json.loads(output)
    # Apple plutil isn't available on Linux CI.
    text = raw.decode("utf-16" if raw.startswith((b"\xff\xfe", b"\xfe\xff")) else "utf-8-sig")
    if path.suffix == ".strings":
        text = "{" + text + "}"
    tokens = re.findall(r'//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\])*"|[{}()=;,]|[^\s{}()=;,"]+', text, re.S)
    tokens = [s for s in tokens if not s.startswith(("//", "/*"))][::-1]

    def expect(symbol):
        check(tokens and tokens.pop() == symbol, f"{path.name} expected {symbol}")

    def read():
        token = tokens.pop()
        if token == "{":
            result = {}
            while tokens[-1] != "}":
                key = read()
                expect("=")
                result[key] = read()
                expect(";")
            expect("}")
            return result
        if token == "(":
            values = []
            while tokens[-1] != ")":
                values.append(read())
                if tokens[-1] != ")":
                    expect(",")
            expect(")")
            return values
        return json.loads(token) if token.startswith('"') else token

    result = read()
    check(not tokens, f"Trailing data in {path}")
    return result


def assets():
    for catalog in (ASSETS, ASSETS / "AppIcon.appiconset", ASSETS / "Backwaters.imageset"):
        spec = json.loads((catalog / "Contents.json").read_text(encoding="utf-8"))
        check(spec["info"]["version"] == 1, f"Unsupported asset metadata in {catalog}")
        if catalog == ASSETS:
            continue
        icon = catalog.suffix == ".appiconset"
        image, = [i for i in spec["images"] if not i.get("appearances") and i.get("filename")]
        check(image["idiom"] == "universal", f"Missing universal image in {catalog}")
        if icon:
            check(image["platform"] == "ios" and image["size"] == "1024x1024",
                  "Expected a single-size iOS AppIcon")
        path = catalog / image["filename"]
        png = path.read_bytes()
        check(png.startswith(b"\x89PNG\r\n\x1a\n"), f"{path.name} is not a PNG")
        pos, chunks = 8, []
        while pos < len(png):
            size, name = struct.unpack_from(">I4s", png, pos)
            end = pos + 8 + size
            crc, = struct.unpack_from(">I", png, end)
            check(zlib.crc32(png[pos + 4:end]) == crc, f"Corrupt PNG chunk in {path.name}")
            chunks.append(name)
            pos = end + 4
        check(chunks and chunks[0] == b"IHDR" and b"IDAT" in chunks and chunks[-1] == b"IEND",
              f"Incomplete PNG in {path.name}")
        width, height, depth, color = struct.unpack_from(">IIBB", png, 16)
        check(width > 0 and height > 0, f"Invalid dimensions for {path.name}")
        if icon:
            check((width, height) == (1024, 1024), "AppIcon must be 1024 × 1024 pixels")
            check(color == 2 and depth == 8 and b"tRNS" not in chunks,
                  "Expected an opaque 8-bit RGB AppIcon without an alpha channel")


def resources(directory):
    integration_bundle(directory / PRIVACY_BUNDLE)
    for name, digest in MODELS.items():
        sha = hashlib.sha256()
        with (directory / name).open("rb") as model:
            for block in iter(lambda: model.read(1024 * 1024), b""):
                sha.update(block)
        check(sha.hexdigest() == digest, f"Unexpected model contents in {directory / name}")
    for name in ("Notices.txt", "RustNotices.html"):
        check((directory / name).stat().st_size > 0, f"Missing notices in {directory / name}")
    policy = json.loads((directory / "Swaram.json").read_text(encoding="utf-8"))
    for language in LANGUAGES:
        localized = policy[language]
        check(localized["policy"] and localized["support"] and localized["sections"]
              and localized["questions"], f"Incomplete {language} support or policy content")


def metadata(directory):
    info = plist(directory / "Info.plist")
    check(info["NSMicrophoneUsageDescription"].strip(), "Missing microphone explanation")
    check(info["UIBackgroundModes"] == ["audio"], "Expected only the audio background mode")
    check(isinstance(info["UILaunchScreen"], dict), "Missing launch screen")
    check("UIApplicationSceneManifest" in info, "Missing scene configuration")
    for language in LANGUAGES:
        strings = openstep(directory / f"{language}.lproj" / "InfoPlist.strings")
        check(strings["NSMicrophoneUsageDescription"].strip(), f"Missing {language} microphone text")
    return info


def project_settings(objects, root, target):
    def configs(node):
        ids = objects[node["buildConfigurationList"]]["buildConfigurations"]
        return {objects[i]["name"]: objects[i]["buildSettings"] for i in ids}

    base, overrides = configs(root), configs(target)
    expected = {
        "TARGETED_DEVICE_FAMILY": "1", "SDKROOT": "iphoneos",
        "IPHONEOS_DEPLOYMENT_TARGET": "17.0", "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
        "INFOPLIST_FILE": "App/Info.plist", "CODE_SIGN_STYLE": "Automatic",
    }
    versions = set()
    for name in ("Debug", "Release"):
        settings = {**base[name], **overrides[name]}
        for key, value in expected.items():
            check(settings[key] == value, f"{name} expected {key} = {value}")
        check("iphoneos" in settings["SUPPORTED_PLATFORMS"].split(), "Missing iPhone device destination")
        bundle = settings["PRODUCT_BUNDLE_IDENTIFIER"]
        version, build = settings["MARKETING_VERSION"], settings["CURRENT_PROJECT_VERSION"]
        check(re.fullmatch(r"[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)+", bundle), f"Invalid bundle ID {bundle}")
        check(re.fullmatch(r"[0-9]+(?:\.[0-9]+){1,2}", version), f"Invalid app version {version}")
        check(re.fullmatch(r"[0-9]+(?:\.[0-9]+){0,2}", build), f"Invalid build number {build}")
        versions.add((bundle, version, build))
    check(len(versions) == 1, "Debug and Release define different bundle IDs or versions")
    check(settings.get("VALIDATE_PRODUCT") == "YES" and settings.get("SKIP_INSTALL") != "YES",
          "Release must validate and install the app in the archive")
    check(settings.get("DEBUG_INFORMATION_FORMAT") == "dwarf-with-dsym", "Release dSYM disabled")
    check(settings.get("DEAD_CODE_STRIPPING") == "YES" and settings.get("ENABLE_BITCODE") != "YES",
          "Review Release stripping and bitcode settings")
    return settings


def membership(objects, root, target, phases):
    paths = {}

    def descend(identifier, parent):
        node = objects[identifier]
        if node.get("sourceTree") == "BUILT_PRODUCTS_DIR":
            return
        check(node["sourceTree"] == "<group>", f"Nonportable reference {node}")
        path = parent / node.get("path", "")
        check(path.exists() and path.resolve().is_relative_to(ROOT), f"Invalid project path {path}")
        paths[identifier] = path
        for child in node.get("children", []):
            descend(child, path)

    def files(phase):
        for entry in phases[phase]["files"]:
            ref = objects[entry]["fileRef"]
            if objects[ref]["isa"] == "PBXVariantGroup":
                yield from (paths[i] for i in objects[ref]["children"])
            else:
                yield paths[ref]

    descend(root["mainGroup"], ROOT)
    sources = list(files("PBXSourcesBuildPhase"))
    for ref in target.get("fileSystemSynchronizedGroups", []):
        folder = paths[ref]
        check(folder.is_dir() and not objects[ref].get("exceptions"), f"Review synced folder {folder}")
        sources.extend(folder.rglob("*.swift"))
    expected = set(APP.rglob("*.swift"))
    check(set(sources) == expected, f"Source membership differs at {set(sources) ^ expected}")
    check(len(set(p.name for p in sources)) == len(sources), "Duplicate Swift source or filename")
    check(APP / "SwaramApp.swift" in sources, "Missing entry point")
    copied = list(files("PBXResourcesBuildPhase"))
    expected = {ASSETS, APP / "PrivacyInfo.xcprivacy"}
    expected.update(APP / f"{lang}.lproj" / "InfoPlist.strings" for lang in LANGUAGES)
    expected.update(p for p in (APP / "Resources").iterdir() if not p.name.startswith("."))
    check(set(copied) == expected and len(copied) == len(expected),
          f"Unexpected or duplicate resource membership. Difference {set(copied) ^ expected}")
    print(f"Checked {len(sources)} Swift sources and {len(copied)} resource entries.")


def package(objects, root, target, phases):
    pinfile = PROJECT / "project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
    pin, = json.loads(pinfile.read_text())["pins"]
    reference, = root["packageReferences"]
    package = objects[reference]
    check(package["repositoryURL"] == pin["location"] == PACKAGE, "Unexpected TinyASRSwift repository")
    check(package["requirement"] == {"kind": "exactVersion", "version": "0.3.0"}
          and pin["identity"] == "tinyasrswift" and pin["state"]["version"] == "0.3.0"
          and pin["state"]["revision"] == REVISION, "TinyASRSwift package pin mismatch")
    product, = target["packageProductDependencies"]
    link, = phases["PBXFrameworksBuildPhase"]["files"]
    check(objects[link]["productRef"] == product and objects[product]["package"] == reference
          and objects[product]["productName"] == "TinyASR", "TinyASR is not linked to Swaram")
    check("PBXCopyFilesBuildPhase" not in phases, "Review unexpected embedded binaries")


def check_project():
    project = openstep(PROJECT / "project.pbxproj")
    objects = project["objects"]
    root = objects[project["rootObject"]]
    target_id, = [i for i in root["targets"] if objects[i]["name"] == "Swaram"]
    target = objects[target_id]
    check(target["productType"] == "com.apple.product-type.application", "Missing iOS app target")
    scheme = ElementTree.parse(PROJECT / "xcshareddata/xcschemes/Swaram.xcscheme")
    archive_entry = scheme.find(".//BuildActionEntry[@buildForArchiving='YES']/BuildableReference")
    archive_action = scheme.find("ArchiveAction")
    check(archive_entry is not None and archive_entry.get("BlueprintIdentifier") == target_id
          and archive_entry.get("ReferencedContainer") == "container:Swaram.xcodeproj"
          and archive_entry.get("BuildableName") == "Swaram.app"
          and archive_action is not None and archive_action.get("buildConfiguration") == "Release",
          "Shared scheme must archive Swaram.app using Release")
    settings = project_settings(objects, root, target)
    phases = {objects[i]["isa"]: objects[i] for i in target["buildPhases"]}
    membership(objects, root, target, phases)
    package(objects, root, target, phases)
    resources(APP / "Resources")
    assets()
    info = metadata(APP)
    for key, variable in (("CFBundleIdentifier", "PRODUCT_BUNDLE_IDENTIFIER"),
                          ("CFBundleExecutable", "EXECUTABLE_NAME"),
                          ("CFBundleShortVersionString", "MARKETING_VERSION"),
                          ("CFBundleVersion", "CURRENT_PROJECT_VERSION")):
        check(info[key] == f"$({variable})", f"Info.plist must resolve {key} from {variable}")
    declarations(APP)
    check(settings["PRODUCT_BUNDLE_IDENTIFIER"] != PRIVACY_ID, "Duplicate privacy bundle identifier")
    print(f"Project checks passed for {settings['PRODUCT_BUNDLE_IDENTIFIER']} "
          f"{settings['MARKETING_VERSION']} ({settings['CURRENT_PROJECT_VERSION']}).")
    return settings


# Apple's five required-reason categories and allowed codes, checked December 2026.
# https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api
REASONS = {
    "FileTimestamp": {"DDA9.1", "C617.1", "3B52.1", "0A2A.1"},
    "SystemBootTime": {"35F9.1", "8FFB.1", "3D61.1"},
    "DiskSpace": {"85F4.1", "E174.1", "7D9E.1", "B728.1"},
    "ActiveKeyboards": {"3EC4.1", "54BD.1"},
    "UserDefaults": {"CA92.1", "1C8F.1", "C56D.1", "AC6B.1"},
}
# Use complete C symbol names. For example, statfs concerns disk space, not file timestamps.
SYMBOLS = {
    "FileTimestamp": r"^_(?:(?:f|l)?stat(?:at)?(?:64)?(?:\$.*)?|f?getattrlist(?:at|bulk)?|"
                     r"NSFile(?:Creation|Modification)Date|NSURL(?:Creation|ContentModification)DateKey)$"
                     r"|(?:creationDateKey|contentModificationDateKey|fileModificationDate)",
    "SystemBootTime": r"^_mach_absolute_time$|systemUptime",
    "DiskSpace": r"^_(?:f?statv?fs(?:64)?(?:\$.*)?|f?getattrlist(?:at)?|NSFileSystem(?:Free)?Size)$"
                 r"|[vV]olume(?:Available|Total)Capacity",
    "ActiveKeyboards": r"activeInputModes",
    "UserDefaults": r"NSUserDefaults|Foundation[0-9]+UserDefaults",
}


def declarations(directory, expected=APP_REASONS):
    privacy = plist(directory / "PrivacyInfo.xcprivacy")
    declared = {}
    for entry in privacy["NSPrivacyAccessedAPITypes"]:
        raw = entry["NSPrivacyAccessedAPIType"]
        category = raw.removeprefix("NSPrivacyAccessedAPICategory")
        reasons = entry["NSPrivacyAccessedAPITypeReasons"]
        check(raw != category and category in REASONS and category not in declared,
              f"Unknown or duplicate privacy category {raw}")
        check(isinstance(reasons, list) and reasons and set(reasons) <= REASONS[category],
              f"Review {category} reason codes {reasons}")
        declared[category] = set(reasons)
    check(privacy.get("NSPrivacyTracking") is False and privacy.get("NSPrivacyTrackingDomains") == []
          and privacy.get("NSPrivacyCollectedDataTypes") == [],
          f"Review tracking or data collection declarations in {directory}")
    check(declared == expected, f"Review required reasons in {directory}. Found {declared}, expected {expected}")
    return set(declared)


def integration_bundle(bundle):
    check(bundle.is_dir() and not bundle.is_symlink(), f"Missing resource bundle {bundle}")
    names = {p.name for p in bundle.iterdir() if p.name != ".DS_Store"}
    check(names == {"Info.plist", "PrivacyInfo.xcprivacy"}, f"Unexpected bundle contents in {bundle}")
    info = plist(bundle / "Info.plist")
    check(info["CFBundleIdentifier"] == PRIVACY_ID and info["CFBundlePackageType"] == "BNDL"
          and "CFBundleExecutable" not in info, f"Expected a codeless Swaram privacy bundle at {bundle}")
    declarations(bundle, {"FileTimestamp": {"C617.1"}})


def tool(*args):
    return subprocess.check_output(["xcrun", *args], text=True, errors="replace")


def check_binary(executable, declared):
    architectures = tool("lipo", "-archs", executable).split()
    check("arm64" in architectures and not set(architectures) - {"arm64", "arm64e"},
          f"Unexpected iPhone executable architectures {architectures}")
    check("EXECUTE" in tool("otool", "-hv", executable), "Not a Mach-O executable")
    commands = tool("otool", "-l", executable)
    check(not re.search(r"\b(?:__LLVM|__bitcode)\b", commands), "Embedded bitcode in final executable")
    # LC_BUILD_VERSION uses Mach-O platform 2 for iOS devices and 7 for simulators.
    platforms = re.findall(r"^\s*platform\s+(\S+)", commands, re.M)
    check(platforms and all(p.lower() in {"2", "ios"} for p in platforms),
          f"Wrong platform in executable {platforms}")
    # Selectors such as systemUptime may be messaged dynamically instead of
    # appearing in the undefined symbol table. Scan the executable, not its inputs.
    names = set(tool("nm", "-u", "-j", executable).splitlines())
    methods = tool("otool", "-v", "-s", "__TEXT", "__objc_methname", executable)
    names.update(re.findall(r"^[0-9a-fA-F]+\s+(\S+)$", methods, re.M))
    check(any(name.startswith("_") for name in names), "Could not inspect binary imports")
    detected = {category for category, pattern in SYMBOLS.items()
                if any(re.search(pattern, name) for name in names)}
    print("Required-reason API indicators found in the executable:", ", ".join(sorted(detected)) or "none")
    check(not detected - declared,
          f"Review imports missing from PrivacyInfo.xcprivacy: {sorted(detected - declared)}")


def check_archive(archive, settings, bundle_id):
    props = plist(archive / "Info.plist")["ApplicationProperties"]
    check(props["ApplicationPath"] == "Applications/Swaram.app", "Expected an iOS app archive")
    app = archive / "Products" / props["ApplicationPath"]
    info = metadata(app)
    expected = {
        "CFBundleIdentifier": bundle_id or settings["PRODUCT_BUNDLE_IDENTIFIER"],
        "CFBundleShortVersionString": settings["MARKETING_VERSION"],
        "CFBundleVersion": settings["CURRENT_PROJECT_VERSION"],
    }
    for key, value in expected.items():
        check(props[key] == info[key] == value, f"Archive {key} must match {value}")
    check(info["CFBundlePackageType"] == "APPL" and info["CFBundleExecutable"] == "Swaram",
          "Unexpected bundle or executable")
    check(info["DTPlatformName"] == "iphoneos" and info["UIDeviceFamily"] == [1],
          "Expected an iPhone device build")
    check(info["MinimumOSVersion"] == settings["IPHONEOS_DEPLOYMENT_TARGET"],
          "Deployment target mismatch")
    sdk = re.fullmatch(r"iphoneos(\d+)(?:\.\d+)*", info["DTSDKName"])
    check(sdk and int(sdk[1]) >= 26 and int(info["DTXcode"]) >= 2600, "Requires Xcode and iOS SDK 26+")
    print(f"Archive built with {info['DTSDKName']} for {info['CFBundleIdentifier']}.")
    check((app / "Assets.car").is_file()
          and info["CFBundleIcons"]["CFBundlePrimaryIcon"]["CFBundleIconName"] == "AppIcon",
          "Missing compiled assets or primary icon")
    resources(app)
    check(info["CFBundleIdentifier"] != PRIVACY_ID, "Duplicate privacy bundle identifier")
    for name in ("Info.plist", "PrivacyInfo.xcprivacy"):
        check(plist(app / PRIVACY_BUNDLE / name) == plist(APP / "Resources" / PRIVACY_BUNDLE / name),
              f"Archive privacy bundle differs from the project in {name}")
    for name in ("Swaram.json", "Notices.txt", "RustNotices.html"):
        check((app / name).read_bytes() == (APP / "Resources" / name).read_bytes(),
              f"Outdated archive resource {name}")
    check(plist(APP / "PrivacyInfo.xcprivacy") == plist(app / "PrivacyInfo.xcprivacy"),
          "Archive privacy manifest differs from the project")
    check(not any(p.suffix in {".a", ".xcframework", ".swift", ".swiftmodule", ".appex", ".framework"}
                  for p in app.rglob("*")), "Review unexpected code embedded in Swaram.app")
    check_binary(app / info["CFBundleExecutable"], declarations(app))
    print("Archive structure and API category checks passed. Review signing and validate in Xcode.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path, help="inspect an existing iOS .xcarchive on macOS")
    parser.add_argument("--bundle-id", help="expected bundle identifier if overridden at archive time")
    args = parser.parse_args()
    if args.bundle_id and not args.archive:
        parser.error("--bundle-id is an archive check and requires --archive")
    settings = check_project()
    if args.archive:
        check_archive(args.archive, settings, args.bundle_id)


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, TypeError, IndexError, OSError, struct.error, ElementTree.ParseError,
            subprocess.CalledProcessError, plistlib.InvalidFileException) as error:
        sys.exit(f"Swaram packaging check failed: {error}")
