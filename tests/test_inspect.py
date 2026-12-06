#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""
Unit tests for src/runners/libexec/aether-inspect.

Synthetic binaries are generated in-memory so the suite runs anywhere.
Optional real-world fixtures (downloaded by you, never committed) are used
when AETHER_FIXTURES points at a directory containing any of:
    apk/*.apk   macho/**/<mach-o file>   dmg/out*/  (an extracted .dmg)
Run:  python3 tests/test_inspect.py -v
"""
import glob
import importlib.machinery
import importlib.util
import io
import json
import lzma
import os
import struct
import sys
import tempfile
import unittest
import zipfile

sys.dont_write_bytecode = True   # don't drop __pycache__ next to the installed helper
HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "..", "src", "runners", "libexec", "aether-inspect")
_loader = importlib.machinery.SourceFileLoader("aether_inspect", SRC)
_spec = importlib.util.spec_from_loader("aether_inspect", _loader)
ai = importlib.util.module_from_spec(_spec)
_loader.exec_module(ai)
FIX = os.environ.get("AETHER_FIXTURES", "")


def build_pe(dlls, machine=0x8664, subsystem=2, clr=False, extra=b""):
    """Build a minimal but structurally valid PE32+ with an import table."""
    sect_va, sect_raw, sect_size = 0x1000, 0x200, 0x200
    # import directory: one descriptor per DLL + terminator, then names
    desc_size = 20 * (len(dlls) + 1)
    names, name_rvas, cursor = b"", [], sect_va + desc_size
    for d in dlls:
        name_rvas.append(cursor + len(names))
        names += d.encode() + b"\0"
    descs = b"".join(struct.pack("<IIIII", 0, 0, 0, rva, 0) for rva in name_rvas) + b"\0" * 20
    section = (descs + names).ljust(sect_size, b"\0")
    e_lfanew = 0x80
    opt_size = 240
    dos = b"MZ" + b"\0" * 0x3A + struct.pack("<I", e_lfanew)
    dos = dos.ljust(e_lfanew, b"\0")
    coff = b"PE\0\0" + struct.pack("<HHIIIHH", machine, 1, 0, 0, 0, opt_size, 0x22)
    opt = bytearray(opt_size)
    struct.pack_into("<H", opt, 0, 0x20B)
    struct.pack_into("<H", opt, 68, subsystem)
    struct.pack_into("<I", opt, 108, 16)
    struct.pack_into("<II", opt, 112 + 1 * 8, sect_va, desc_size)
    if clr:
        struct.pack_into("<II", opt, 112 + 14 * 8, 0x2000, 72)
    sect_hdr = b".idata\0\0" + struct.pack("<IIIIIIHHI", sect_size, sect_va, sect_size, sect_raw, 0, 0, 0, 0, 0)
    head = (dos + coff + bytes(opt) + sect_hdr).ljust(sect_raw, b"\0")
    return head + section + extra


def build_macho(dylibs, cputype=0x01000007):
    cmds = b""
    for d in dylibs:
        name = d.encode() + b"\0"
        size = (24 + len(name) + 7) // 8 * 8
        cmds += struct.pack("<IIIIII", 0xC, size, 24, 2, 0x10000, 0x10000) + name.ljust(size - 24, b"\0")
    hdr = struct.pack("<IiiIIIII", 0xFEEDFACF, cputype, 3, 2, len(dylibs), len(cmds), 0x85, 0)
    return hdr + cmds


class PETests(unittest.TestCase):
    def _run(self, data, name="app.exe"):
        with tempfile.TemporaryDirectory() as td:
            p = os.path.join(td, name)
            with open(p, "wb") as f:
                f.write(data)
            return ai.inspect_pe(p)

    def test_imports_and_runtime_hints(self):
        r = self._run(build_pe(["KERNEL32.dll", "MSVCP140.dll", "VCRUNTIME140_1.dll", "d3d11.dll", "d3dx9_43.dll"]))
        self.assertEqual(r["format"], "pe32+")
        self.assertEqual(r["machine"], "amd64")
        self.assertEqual(r["subsystem"], "gui")
        self.assertIn("msvcp140.dll", r["imports"])
        self.assertEqual(r["suggested_verbs"], ["vcrun2022", "d3dx9"])
        self.assertEqual(r["graphics_apis"], ["d3d11"])
        self.assertFalse(r["dotnet"])

    def test_dotnet_and_arm64(self):
        r = self._run(build_pe(["mscoree.dll"], machine=0xAA64, clr=True))
        self.assertTrue(r["dotnet"])
        self.assertEqual(r["machine"], "arm64")

    def test_installer_detection(self):
        r = self._run(build_pe(["kernel32.dll"], extra=b"..Inno Setup Setup Data (6.2.0).."))
        self.assertEqual(r["installer"], "inno")
        r = self._run(build_pe(["kernel32.dll"]), name="FooSetup.exe")
        self.assertEqual(r["installer"], "generic")

    def test_dos_and_ne(self):
        dos = b"MZ" + b"\0" * 0x3A + struct.pack("<I", 0x40) + b"NE" + b"\0" * 60
        self.assertEqual(self._run(dos)["format"], "ne")
        with self.assertRaises(ai.NotOurType):
            self._run(b"\x7fELF" + b"\0" * 100)

    def test_pip_launchers_if_available(self):
        for p in glob.glob(os.path.join(os.path.dirname(io.__file__), "site-packages", "pip", "_vendor", "distlib", "*.exe")):
            r = ai.inspect_pe(p)
            self.assertIn(r["machine"], ("amd64", "i386", "arm64"))
            self.assertIn("kernel32.dll", r["imports"])


class MachOTests(unittest.TestCase):
    def _run(self, data):
        with tempfile.TemporaryDirectory() as td:
            p = os.path.join(td, "bin")
            with open(p, "wb") as f:
                f.write(data)
            return ai.inspect_macho(p)

    def test_cli(self):
        r = self._run(build_macho(["/usr/lib/libSystem.B.dylib"]))
        self.assertEqual(r["archs"], ["x86_64"])
        self.assertEqual(r["class"], "cli")
        self.assertTrue(r["darling_compatible_arch"])

    def test_gui_and_electron(self):
        r = self._run(build_macho(["/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit"]))
        self.assertEqual(r["class"], "gui-cocoa")
        r = self._run(build_macho(["@rpath/Electron Framework.framework/Electron Framework"]))
        self.assertEqual(r["class"], "electron")

    def test_fat_binary_arm64_only_slice(self):
        a = build_macho(["/usr/lib/libSystem.B.dylib"], cputype=0x0100000C)
        off = 0x1000
        fat = struct.pack(">II", 0xCAFEBABE, 1) + struct.pack(">iiIII", 0x0100000C, 0, off, len(a), 12)
        r = self._run(fat.ljust(off, b"\0") + a)
        self.assertTrue(r["fat"])
        self.assertEqual(r["archs"], ["arm64"])
        self.assertFalse(r["darling_compatible_arch"])

    def test_java_class_is_not_macho(self):
        with self.assertRaises(ai.NotOurType):
            self._run(struct.pack(">IHH", 0xCAFEBABE, 0, 61) + b"\0" * 64)

    def test_real_fixture(self):
        cands = [p for p in glob.glob(os.path.join(FIX, "macho", "**", "*"), recursive=True)
                 if os.path.isfile(p) and os.access(p, os.X_OK)] if FIX else []
        if not cands:
            self.skipTest("no Mach-O fixture")
        r = ai.inspect_macho(cands[0])
        self.assertTrue(r["archs"])


class APKTests(unittest.TestCase):
    def test_real_apk_and_xapk_wrapper(self):
        apks = glob.glob(os.path.join(FIX, "apk", "*.apk")) if FIX else []
        if not apks:
            self.skipTest("no APK fixture (set AETHER_FIXTURES)")
        r = ai.inspect_apk(apks[0])
        self.assertEqual(r["kind"], "apk")
        self.assertRegex(r["package"], r"^[a-zA-Z][\w.]+$")
        self.assertIsInstance(r["version_code"], int)
        with tempfile.TemporaryDirectory() as td:
            x = os.path.join(td, "game.xapk")
            with zipfile.ZipFile(x, "w") as z:
                z.write(apks[0], r["package"] + ".apk")
                z.writestr("config.arm64_v8a.apk", b"PK\5\6" + b"\0" * 18)
                z.writestr("manifest.json", json.dumps({"package_name": r["package"], "name": "Game",
                                                         "version_name": "1.0", "expansions": []}))
            b = ai.inspect_apk(x)
            self.assertEqual(b["kind"], "bundle")
            self.assertEqual(b["package"], r["package"])
            self.assertIn("arm64-v8a", b["abis"])
            self.assertTrue(b["needs_arm_translation"])
            self.assertEqual(len(b["apks"]), 2)

    def test_not_an_apk(self):
        with tempfile.TemporaryDirectory() as td:
            p = os.path.join(td, "x.apk")
            with zipfile.ZipFile(p, "w") as z:
                z.writestr("hello.txt", "hi")
            with self.assertRaises(ai.NotOurType):
                ai.inspect_apk(p)


class MiscTests(unittest.TestCase):
    def test_pbzx(self):
        payload = b"070707" + b"cpio-ish" * 100
        chunk = lzma.compress(payload, format=lzma.FORMAT_XZ)
        with tempfile.TemporaryDirectory() as td:
            src, dst = os.path.join(td, "Payload"), os.path.join(td, "out.cpio")
            with open(src, "wb") as f:
                f.write(b"pbzx" + struct.pack(">Q", 0x1000000) + struct.pack(">QQ", 0x1000000, len(chunk)) + chunk)
            self.assertEqual(ai.pbzx_decode(src, dst)["chunks"], 1)
            with open(dst, "rb") as f:
                self.assertEqual(f.read(), payload)

    def test_appimage_magic(self):
        with tempfile.TemporaryDirectory() as td:
            p = os.path.join(td, "x.AppImage")
            with open(p, "wb") as f:
                f.write(b"\x7fELF\x02\x01\x01\x00AI\x02" + b"\0" * 7 + struct.pack("<H", 62) + b"\0" * 40)
            r = ai.inspect_appimage(p)
            self.assertEqual((r["appimage_type"], r["arch"], r["is_appimage"]), (2, "x86_64", True))

    def test_bundle_scan_synthetic(self):
        with tempfile.TemporaryDirectory() as td:
            app = os.path.join(td, "Vol", "Tool.app", "Contents")
            os.makedirs(os.path.join(app, "MacOS"))
            with open(os.path.join(app, "Info.plist"), "wb") as f:
                import plistlib
                plistlib.dump({"CFBundleExecutable": "tool", "CFBundleName": "Tool",
                               "CFBundleIdentifier": "org.example.tool"}, f, fmt=plistlib.FMT_BINARY)
            with open(os.path.join(app, "MacOS", "tool"), "wb") as f:
                f.write(build_macho(["/usr/lib/libSystem.B.dylib"]))
            open(os.path.join(td, "Vol", "Font.otf"), "wb").close()
            os.symlink("/Applications", os.path.join(td, "Vol", "Applications"))
            r = ai.inspect_bundle(td)
            self.assertEqual([a["name"] for a in r["apps"]], ["Tool"])
            single = ai.inspect_bundle(os.path.join(td, "Vol", "Tool.app"))   # --app mode
            self.assertEqual([a["name"] for a in single["apps"]], ["Tool"])
            self.assertEqual(single["fonts"], [])
            self.assertEqual(r["apps"][0]["class"], "cli")
            self.assertEqual(len(r["fonts"]), 1)

    def test_real_dmg_extraction_fixture(self):
        outs = [d for d in glob.glob(os.path.join(FIX, "dmg", "out*")) if os.path.isdir(d)] if FIX else []
        if not outs:
            self.skipTest("no extracted DMG fixture")
        r = ai.inspect_bundle(outs[0])
        self.assertTrue(r["apps"])
        self.assertIn(r["apps"][0]["class"], ("gui-cocoa", "electron", "qt", "cli", "unknown"))


if __name__ == "__main__":
    unittest.main()
