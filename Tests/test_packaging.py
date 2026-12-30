"""Negative and positive tests for the offline package checks, without signing or building an app."""
import json
import io
import plistlib
import runpy
import shutil
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
check = runpy.run_path(str(ROOT / "Scripts/check-project.py"))


class PackagingTests(unittest.TestCase):
    def test_portable_project_parser(self):
        project = ROOT / "Swaram.xcodeproj" / "project.pbxproj"
        expected = check["openstep"](project)
        with patch.object(sys, "platform", "linux"):
            self.assertEqual(check["openstep"](project), expected)
            check["check_project"]()

    def test_unreviewed_pin_fails(self):
        with tempfile.TemporaryDirectory() as temp:
            project = Path(temp)
            resolved = Path("project.xcworkspace/xcshareddata/swiftpm/Package.resolved")
            lock = json.loads((check["PROJECT"] / resolved).read_text())
            lock["pins"][0]["state"]["revision"] = "0" * 40
            (project / resolved).parent.mkdir(parents=True)
            (project / resolved).write_text(json.dumps(lock))
            spec = check["openstep"](check["PROJECT"] / "project.pbxproj")
            root = spec["objects"][spec["rootObject"]]
            with patch.dict(check["package"].__globals__, PROJECT=project):
                with self.assertRaisesRegex(ValueError, "pin mismatch"):
                    check["package"](spec["objects"], root, {}, {})

    def test_reason_belongs_to_category(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "PrivacyInfo.xcprivacy"
            plist = {"NSPrivacyAccessedAPITypes": [
                {"NSPrivacyAccessedAPIType": "NSPrivacyAccessedAPICategoryDiskSpace",
                 "NSPrivacyAccessedAPITypeReasons": ["CA92.1"]}
            ]}
            path.write_bytes(plistlib.dumps(plist))
            with self.assertRaisesRegex(ValueError, "DiskSpace"):
                check["declarations"](path.parent)

    def test_app_privacy_drift(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "PrivacyInfo.xcprivacy"
            original = (ROOT / "App" / path.name).read_bytes()
            for key, value in (("NSPrivacyTracking", True), ("NSPrivacyTrackingDomains", ["example.org"]),
                               ("NSPrivacyCollectedDataTypes", [{}])):
                with self.subTest(key=key):
                    manifest = plistlib.loads(original)
                    manifest[key] = value
                    path.write_bytes(plistlib.dumps(manifest))
                    with self.assertRaisesRegex(ValueError, "tracking or data collection"):
                        check["declarations"](path.parent)
            manifest = plistlib.loads(original)
            for entry in manifest["NSPrivacyAccessedAPITypes"]:
                reasons = entry["NSPrivacyAccessedAPITypeReasons"]
                for reason in reasons.copy():
                    with self.subTest(reason=reason):
                        reasons.remove(reason)
                        path.write_bytes(plistlib.dumps(manifest))
                        with self.assertRaisesRegex(ValueError, "reason"):
                            check["declarations"](path.parent)
                        reasons.append(reason)

    def test_privacy_bundle_is_codeless_and_model_only(self):
        with tempfile.TemporaryDirectory() as temp:
            bundle = Path(temp) / "TinyASRPrivacy.bundle"
            shutil.copytree(ROOT / "App" / "Resources" / bundle.name, bundle)
            check["integration_bundle"](bundle)
            path = bundle / "PrivacyInfo.xcprivacy"
            original = path.read_bytes()
            path.write_bytes(original.replace(b"C617.1", b"3B52.1"))
            with self.assertRaisesRegex(ValueError, "required reasons"):
                check["integration_bundle"](bundle)
            path.write_bytes(original)
            info = bundle / "Info.plist"
            metadata = plistlib.loads(info.read_bytes())
            metadata["CFBundleExecutable"] = "Example"
            info.write_bytes(plistlib.dumps(metadata))
            with self.assertRaisesRegex(ValueError, "codeless"):
                check["integration_bundle"](bundle)

    def test_archive_imports_and_platform(self):
        # Representative output from Apple command-line tools. The symbols are fixtures.
        responses = {
            ("lipo", "-archs"): "arm64",
            ("otool", "-hv"): "MH_MAGIC_64 ARM64 ALL 0x00 EXECUTE",
            ("otool", "-l"): "cmd LC_BUILD_VERSION\n platform 2\n minos 17.0",
            ("nm", "-u", "-j"): "_fstatat\n_NSURLVolumeAvailableCapacityKey\n_OBJC_CLASS_$_NSUserDefaults",
            ("otool", "-v", "-s", "__TEXT", "__objc_methname"):
                "0000000101234567  systemUptime\n0000000101234578  activeInputModes",
        }

        def fake_tool(*args):
            return responses[args[:-1]]

        check_binary = check["check_binary"]
        with patch.dict(check_binary.__globals__, tool=fake_tool), redirect_stdout(io.StringIO()):
            categories = set(check["REASONS"])
            check_binary("Swaram", categories)
            for category in categories:
                with self.subTest(category=category), self.assertRaisesRegex(ValueError, category):
                    check_binary("Swaram", categories - {category})
            responses["otool", "-l"] = "platform 2\nsegname __LLVM"
            with self.assertRaisesRegex(ValueError, "bitcode"):
                check_binary("Swaram", categories)
            responses["otool", "-l"] = "platform 7"
            with self.assertRaisesRegex(ValueError, "platform"):
                check_binary("Swaram", categories)


if __name__ == "__main__":
    unittest.main()
