#!/usr/bin/env python3
"""Build a universal macOS bundle or run isolated tests with the Command Line Tools."""
import argparse
import hashlib
import os
from pathlib import Path
import platform
import plistlib
import re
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
    for name in ("BLEUnlock.app", APP):
        path = Path("/Applications") / name / "Contents/Resources"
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
    driver = BUILD / ("reminder-" + obj.name)
    run("xcrun", "clang", "-target", target, "-isysroot", SDK, "-O2", "-fobjc-arc",
        "-c", "BLEUnlock/ReminderHardware.m", "-o", driver)
    options = ["-D", "SESSION_TESTS", "tests/main.swift"] if tests else ["-O", "-whole-module-optimization"]
    run("xcrun", "swiftc", "-swift-version", "5", "-sdk", SDK, "-target", target,
        "-module-cache-path", BUILD / "module-cache", "-module-name", "BLEUnlock",
        "-file-prefix-map", str(ROOT) + "=.", "-import-objc-header", "BLEUnlock/BLEUnlock-Bridging-Header.h",
        "-framework", "IOKit", "-F", SDK + "/System/Library/PrivateFrameworks",
        "-framework", "MediaRemote", "-framework", "login", *options,
        *sorted(Path("BLEUnlock").glob("*.swift")), obj, driver, "-o", exe)
    return exe


def verify(app):
    run("codesign", "--verify", "--strict", "--all-architectures", "--verbose=2", app)


SERVICE = BUNDLE_ID + ".Power"
ARCHS = ("arm64", "x86_64")


def paired_requirement(path, identifier, archs):
    hashes = []
    for arch in archs:
        data = subprocess.check_output(["codesign", "-dvvv", "--arch", arch, path],
                                       stderr=subprocess.STDOUT, text=True)
        token = re.search(r"^CDHash=([0-9a-f]{40})$", data, flags=re.M).group(1)
        hashes.append('cdhash H"' + token + '"')
    requirement = 'identifier "' + identifier + '" and (' + ' or '.join(hashes) + ')'
    run("codesign", "--verify", "--strict", "--all-architectures", "-R=" + requirement, path)
    return requirement


def power_tests(xpc=False):
    exe = BUILD / ("xpc-tests" if xpc else "power-tests")
    sources = ["BLEUnlock/PowerProtocol.swift", "PowerService/PowerGuard.swift",
               "PowerService/Safety.swift", "tests/FakePolicy.swift"]
    if xpc:
        sources.extend(["BLEUnlock/PowerConnection.swift", "PowerService/PowerServer.swift",
                        "tests/xpc/main.swift"])
    else:
        sources.append("tests/power/main.swift")
    run("xcrun", "swiftc", "-swift-version", "5", "-module-cache-path", BUILD / "module-cache",
        "-D", "POWER_TESTS", "-framework", "IOKit", "-framework", "SystemConfiguration",
        *sources, "-o", exe)
    if xpc:
        ident = BUNDLE_ID + ".Test"
        run("codesign", "--force", "--timestamp=none", "--options", "runtime", "-s", "-", "-i", ident, exe)
        run(exe, paired_requirement(exe, ident, [platform.machine()]))
    else:
        run(exe)


def package_service(stage, app, version, build_number):
    requirement = paired_requirement(app, BUNDLE_ID, ARCHS)
    pairing = stage / "PairedClient.swift"
    pairing.write_text('let pairedClientRequirement = #"' + requirement + '"#\n')
    slices = []
    for arch in ARCHS:
        exe = stage / ("service-" + arch)
        run("xcrun", "swiftc", "-swift-version", "5", "-sdk", SDK, "-target", arch + "-apple-macos" + VERSION,
            "-O", "-whole-module-optimization", "-module-name", "BLEUnlockPower",
            "-module-cache-path", BUILD / "module-cache", "-file-prefix-map", str(ROOT) + "=.",
            "-framework", "IOKit", "-framework", "SystemConfiguration",
            "BLEUnlock/PowerProtocol.swift", *sorted(Path("PowerService").glob("*.swift")), pairing, "-o", exe)
        slices.append(exe)
    root = stage / "root"
    helper = root / "Library/PrivilegedHelperTools" / SERVICE
    plist = root / "Library/LaunchDaemons" / (SERVICE + ".plist")
    helper.parent.mkdir(parents=True)
    plist.parent.mkdir(parents=True)
    # Preserve the system directory's sticky bit on machines which use it.
    installed = Path("/Library/PrivilegedHelperTools")
    sticky = (installed.stat().st_mode & 0o1000) if installed.is_dir() else 0
    helper.parent.chmod(0o755 | sticky)
    run("xcrun", "lipo", "-create", *slices, "-output", helper)
    helper.chmod(0o755)
    run("codesign", "--force", "--timestamp=none", "--options", "runtime", "-s", "-", "-i", SERVICE, helper)
    verify(helper)
    plist.write_bytes(plistlib.dumps({
        "Label": SERVICE, "ProgramArguments": ["/" + str(helper.relative_to(root))],
        "AssociatedBundleIdentifiers": [BUNDLE_ID], "MachServices": {SERVICE: True},
        "RunAtLoad": True, "KeepAlive": {"SuccessfulExit": False},
        "ProcessType": "Background", "ExitTimeOut": 20
    }))
    plist.chmod(0o644)
    run("plutil", "-lint", plist)
    for script in ("preinstall", "postinstall"):
        run("/bin/sh", "-n", Path("Installer") / script)
    pkg = stage / ("BLEUnlock-Awake-Power-" + version + ".pkg")
    run("pkgbuild", "--root", root, "--scripts", "Installer", "--ownership", "recommended",
        "--identifier", SERVICE, "--version", str(build_number), "--install-location", "/", pkg)
    unpacked = stage / "unpacked-pkg"
    run("pkgutil", "--expand-full", pkg, unpacked)
    payload = unpacked / "Payload"
    expected = {helper.relative_to(root), plist.relative_to(root)}
    if {p.relative_to(payload) for p in payload.rglob("*") if p.is_file()} != expected:
        raise ValueError("Unexpected helper package contents")
    for path in expected:
        if (payload / path).read_bytes() != (root / path).read_bytes():
            raise ValueError("Package verification failed: " + str(path))
    verify(payload / helper.relative_to(root))
    return pkg


def save_artifact(path):
    archive = path.replace(BUILD / path.name)
    checksum = digest(archive.read_bytes()) + "  " + archive.name + "\n"
    archive.with_suffix(archive.suffix + ".sha256").write_text(checksum)
    print(checksum.strip())


def sign_app(app, identity):
    options = ["codesign", "--force", "--options", "runtime", "--timestamp=none"]
    if identity is None:
        run(*options, "--sign", "-", app)
        return
    # A local self-signed identity stays in Keychain. Pin the leaf and the
    # bundle ID, independently of the helper's per-build client check.
    if not re.fullmatch(r"[a-fA-F0-9]{40}", identity):
        raise ValueError("Expected a local signing certificate SHA-1 fingerprint")
    requirement = f'identifier "{BUNDLE_ID}" and certificate leaf = H"{identity}"'
    run(*options, "--sign", identity, "--requirements", "=designated => " + requirement, app)
    run("codesign", "--verify", "--strict", "--all-architectures", "-R=" + requirement, app)


def package(stage, identity):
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
    slices = [compile_swift(arch) for arch in ARCHS]
    run("xcrun", "lipo", "-create", *slices, "-output", executables / "BLEUnlock")
    sign_app(app, identity)
    verify(app)
    archive = BUILD / ("BLEUnlock-Awake-" + info["CFBundleShortVersionString"] + ".zip")
    packed = stage / archive.name
    run("ditto", "-c", "-k", "--norsrc", "--noextattr", "--keepParent", app, packed)
    run("ditto", "-x", "-k", packed, stage / "verify")
    verify(stage / "verify" / APP)
    pkg = package_service(stage, stage / "verify" / APP, info["CFBundleShortVersionString"], info["CFBundleVersion"])
    save_artifact(packed)
    save_artifact(pkg)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["test", "smoke", "package"], default="package", nargs="?")
    parser.add_argument("--sign-local", metavar="FINGERPRINT",
                        help="Use a fixed local signing certificate from Keychain for the app")
    args = parser.parse_args()
    if args.mode == "package":
        with TemporaryDirectory() as temp:
            package(Path(temp), args.sign_local)
    else:
        power_tests(xpc=args.mode == "smoke")
        run(compile_swift(platform.machine(), tests=True), args.mode)
