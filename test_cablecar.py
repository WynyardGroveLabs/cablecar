#!/usr/bin/env python3
"""Checks the rules that decide when a build or copy step can be skipped. Run: python3 test_cablecar.py"""
import importlib.machinery
import importlib.util
import os
import sys
import tempfile
import unittest
from pathlib import Path

sys.dont_write_bytecode = True
loader = importlib.machinery.SourceFileLoader("cablecar", str(Path(__file__).with_name("cablecar")))
cablecar = importlib.util.module_from_spec(importlib.util.spec_from_loader("cablecar", loader))
loader.exec_module(cablecar)


class Provable(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(os.path.realpath(self.tmp.name)) / "My App"
        self.derived = self.root.parent / "derived"
        self.write("App.xcodeproj/project.pbxproj", 'path = App.swift; sourceTree = "<group>";')
        self.write("App.swift", "let a = 1")

    def write(self, name, text):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)

    def record(self, text):
        path = self.derived / "Build/Intermediates.noindex/App.d"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)

    def provable(self):
        return cablecar.is_provable(self.root, cablecar.source_files(self.root), self.derived,
                                    "/Applications/Xcode.app/Contents/Developer")

    def test_plain_project(self):
        self.assertTrue(self.provable())

    def test_framework_search_path_is_not_an_input(self):
        self.write("App.xcodeproj/project.pbxproj",
                   'LD_RUNPATH_SEARCH_PATHS = "$(inherited) @executable_path/../../Frameworks";')
        self.assertTrue(self.provable())

    def test_reaching_outside_the_folder(self):
        for name, text in {
            "App.xcodeproj/project.pbxproj": "isa = PBXShellScriptBuildPhase;",
            "A.xcodeproj/project.pbxproj": "path = ../Shared/B.swift;",
            "B.xcodeproj/project.pbxproj": 'HEADER_SEARCH_PATHS = "$(HOME)/include";',
            "C.xcodeproj/project.pbxproj": "path = /opt/thing.a;",
            "Config.xcconfig": '#include "../Secrets.xcconfig"',
            "App.xcworkspace/contents.xcworkspacedata": 'location = "group:../Other.xcodeproj"',
            "App.xcodeproj/xcshareddata/xcschemes/App.xcscheme": "<ExecutionAction>",
            "Kit/Package.swift": '.package(path: "../../Other")',
        }.items():
            with self.subTest(name):
                self.setUp()
                self.write(name, text)
                self.assertFalse(self.provable())

    def test_compiler_read_a_file_elsewhere(self):
        inside = str(self.root / "App.swift").replace(" ", "\\ ")
        self.record("dependencies: \\\n  %s \\\n  /Applications/Xcode.app/Contents/Developer/x.h\n" % inside)
        self.assertTrue(self.provable())
        self.record("dependencies: %s /Users/Shared/other.h\n" % inside)
        self.assertFalse(self.provable())

    def test_linked_folder_is_unknown(self):
        (self.root / "Linked").symlink_to("/usr/share")
        self.assertIsNone(cablecar.source_files(self.root))

    def test_every_kind_of_edit_is_noticed(self):
        seen = {cablecar.digest_files(cablecar.source_files(self.root))}
        self.write("App.swift", "let a = 2")
        seen.add(cablecar.digest_files(cablecar.source_files(self.root)))
        self.write("New.swift", "")
        seen.add(cablecar.digest_files(cablecar.source_files(self.root)))
        (self.root / "New.swift").rename(self.root / "Renamed.swift")
        seen.add(cablecar.digest_files(cablecar.source_files(self.root)))
        self.assertEqual(len(seen), 4)


class Cable(unittest.TestCase):
    def test_only_known_usb3_devices_get_cable_advice(self):
        for name in ("iPhone 15 Pro", "iPhone 18 Pro Max", "iPad Pro 11-inch (M5)", "iPad Air 13-inch (M3)"):
            self.assertTrue(cablecar.has_usb3(name), name)
        for name in ("iPhone 14 Pro", "iPhone 17", "iPhone 16e", "iPhone Air", "iPad (A16)", None):
            self.assertFalse(cablecar.has_usb3(name), name)


if __name__ == "__main__":
    unittest.main()
