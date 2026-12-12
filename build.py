#!/usr/bin/env python3
"""Build a universal macOS bundle or run isolated tests with the Command Line Tools."""
import argparse
import hashlib
import os
from pathlib import Path
import platform
import plistlib
import subprocess
from tempfile import TemporaryDirectory
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parent
os.chdir(ROOT)
BUILD = Path("build")
BUILD.mkdir(exist_ok=True)
NAME = "BLEUnlock Awake"
APP = NAME + ".app"
BUNDLE_ID = "io.github.homekevin001.BLEUnlockAwake"
VERSION = "13.0"
SDK = subprocess.check_output(["xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True).strip()
URL = "https://github.com/ts1/BLEUnlock/releases/download/1.12.2/BLEUnlock-1.12.2.zip"
ARCHIVE_HASH = "9ceddc874cf519efc7411c8340abab9e1ff8a4b5b252eff6ca32a94b8cafef5b"
RESOURCES = {
    "AppIcon.icns": "a0a81b7815f44085851ed3a9b1d4f7128466cc5590f5932549c13a42cc68d922",
    "Assets.car": "59ce9c42efa64597c2c2f4c1ffd532a1f052192c61f02f9b889866d402513474",
    "Base.lproj/AboutBox.nib": "5e578f404bc6b8771dd8021d442d696dc2aee375644b36762fe3e2ff411bdb17",
    "Base.lproj/MainMenu.nib": "aea76362d91064b3fe38b59e254db8a8f4d93ea61ba499eb1a2ba822c64ee1f2",
}


def run(*args):
    subprocess.run(args, check=True)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def ui_resources():
    path = Path("/Applications/BLEUnlock.app/Contents/Resources")
    if all((path / k).is_file() for k in RESOURCES):
        files = {k: (path / k).read_bytes() for k in RESOURCES}
        if all(digest(files[k]) == v for k, v in RESOURCES.items()):
            return files
    archive = BUILD / "BLEUnlock-1.12.2.zip"
    if not archive.is_file() or digest(archive.read_bytes()) != ARCHIVE_HASH:
        run("curl", "--proto", "=https", "--proto-redir", "=https", "-fLsS",
            "--retry", "3", "-o", archive, URL)
    if digest(archive.read_bytes()) != ARCHIVE_HASH:
        raise ValueError("Upstream checksum mismatch")
    with ZipFile(archive) as z:
        return {k: z.read("BLEUnlock.app/Contents/Resources/" + k) for k in RESOURCES}


def compile_swift(arch, tests=False):
    target = arch + "-apple-macos" + VERSION
    obj = BUILD / (arch + ("-test.o" if tests else ".o"))
    exe = BUILD / ("SessionTests" if tests else "BLEUnlock-" + arch)
    run("xcrun", "clang", "-target", target, "-isysroot", SDK, "-O2", "-c",
        "BLEUnlock/lowlevel.c", "-o", obj)
    options = ["-D", "SESSION_TESTS", "tests/main.swift"] if tests else ["-O", "-whole-module-optimization"]
    run("xcrun", "swiftc", "-swift-version", "5", "-sdk", SDK, "-target", target,
        "-module-cache-path", BUILD / "module-cache", "-module-name", "BLEUnlock",
        "-file-prefix-map", str(ROOT) + "=.", "-import-objc-header", "BLEUnlock/BLEUnlock-Bridging-Header.h",
        "-framework", "IOKit", "-F", SDK + "/System/Library/PrivateFrameworks",
        "-framework", "MediaRemote", "-framework", "login", *options,
        *sorted(Path("BLEUnlock").glob("*.swift")), obj, "-o", exe)
    return exe


def verify(app):
    run("codesign", "--verify", "--strict", "--all-architectures", "--verbose=2", app)


def package(stage):
    app = stage / APP
    contents = app / "Contents"
    resources = contents / "Resources"
    executables = contents / "MacOS"
    executables.mkdir(parents=True)
    for key, data in ui_resources().items():
        if digest(data) != RESOURCES[key]:
            raise ValueError("Resource checksum mismatch: " + key)
        path = resources / key
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
    for source in sorted(Path("BLEUnlock").glob("*.lproj/*.strings")):
        path = resources / source.relative_to("BLEUnlock")
        path.parent.mkdir(parents=True, exist_ok=True)
        run("plutil", "-convert", "binary1", "-o", path, source)
    for name in ("LICENSE", "LICENSE-APACHE", "NOTICE"):
        (resources / (name + ".txt")).write_bytes(Path(name).read_bytes())
    info = plistlib.loads(Path("BLEUnlock/Info.plist").read_bytes())
    info.update(CFBundleExecutable="BLEUnlock", CFBundleName=NAME, CFBundleIdentifier=BUNDLE_ID,
                CFBundleIconFile="AppIcon", LSMinimumSystemVersion=VERSION, CFBundleDevelopmentRegion="en",
                CFBundleSupportedPlatforms=["MacOSX"])
    if "$(" in str(info):
        raise ValueError("Unresolved build setting")
    (contents / "Info.plist").write_bytes(plistlib.dumps(info))
    slices = [compile_swift(arch) for arch in ("arm64", "x86_64")]
    run("xcrun", "lipo", "-create", *slices, "-output", executables / "BLEUnlock")
    run("codesign", "--force", "--options", "runtime", "--timestamp=none", "--sign", "-", app)
    verify(app)
    archive = BUILD / ("BLEUnlock-Awake-" + info["CFBundleShortVersionString"] + ".zip")
    packed = stage / archive.name
    run("ditto", "-c", "-k", "--norsrc", "--noextattr", "--keepParent", app, packed)
    run("ditto", "-x", "-k", packed, stage / "verify")
    verify(stage / "verify" / APP)
    packed.replace(archive)
    checksum = digest(archive.read_bytes()) + "  " + archive.name + "\n"
    archive.with_suffix(".zip.sha256").write_text(checksum)
    print(checksum.strip())


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["test", "smoke", "package"], default="package", nargs="?")
    args = parser.parse_args()
    if args.mode == "package":
        with TemporaryDirectory() as temp:
            package(Path(temp))
    else:
        run(compile_swift(platform.machine(), tests=True), args.mode)
