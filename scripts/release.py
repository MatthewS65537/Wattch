"""Build a universal Wattch archive and a signed Sparkle feed. Never publishes."""

import argparse
import base64
import hashlib
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tempfile
import time
import xml.etree.ElementTree as ET

NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
ET.register_namespace("sparkle", NS)
SP = "{" + NS + "}"
APP_ID = "com.matthews65537.Wattch"
RELEASES = "https://github.com/MatthewS65537/Wattch/releases/download"


def version(label):
    match = re.fullmatch(r"(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-(alpha|beta|rc)\.([1-9]\d*))?", label, re.ASCII)
    if not match:
        raise SystemExit("Expected X.Y.Z optionally followed by -alpha.N, -beta.N or -rc.N")
    return (*map(int, match.groups()[:3]), ("alpha", "beta", "rc", None).index(match[4]), int(match[5] or 0))


def appcast(label, build, archive, signature, previous):
    root = ET.Element("rss", version="2.0")
    channel = ET.SubElement(root, "channel")
    ET.SubElement(channel, "title").text = "Wattch"
    ET.SubElement(channel, SP + "bundleIdentifier").text = APP_ID
    item = ET.SubElement(channel, "item")
    ET.SubElement(item, "title").text = "Wattch " + label
    ET.SubElement(item, SP + "version").text = str(build)
    ET.SubElement(item, SP + "shortVersionString").text = label
    ET.SubElement(item, SP + "minimumSystemVersion").text = "14.0"
    if "-" in label:
        ET.SubElement(item, SP + "channel").text = "preview"
    ET.SubElement(item, "enclosure", {
        "url": f"{RELEASES}/v{label}/{archive.name}",
        "type": "application/octet-stream",
        "length": str(archive.stat().st_size),
        SP + "edSignature": signature,
    })
    if previous:
        old = ET.parse(previous).find("channel")
        if old.findtext(SP + "bundleIdentifier") != APP_ID:
            raise SystemExit("Unexpected feed identifier")
        for entry in old.findall("item"):
            if int(entry.findtext(SP + "version")) >= build or version(entry.findtext(SP + "shortVersionString")) >= version(label):
                raise SystemExit("Both version and build must increase")
            if "-" in label and entry.find(SP + "channel") is None:
                channel.append(entry)
    return ET.ElementTree(root)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("label")
    parser.add_argument("build", type=int)
    parser.add_argument("output", type=Path)
    feeds = parser.add_mutually_exclusive_group(required=True)
    feeds.add_argument("--previous", type=Path)
    feeds.add_argument("--first", action="store_true")
    parser.add_argument("--self-test", action="store_true", help="Use disposable keys, never for distribution")
    args = parser.parse_args()
    label = args.label
    if version(label) <= version("0.1.0-alpha.2") or args.build <= 2:
        parser.error("Release must be newer than development build 2 (0.1.0-alpha.2)")
    args.output.mkdir()
    with tempfile.TemporaryDirectory() as work:
        derived = Path(work)
        common = ["xcodebuild", "-project", "Wattch.xcodeproj", "-scheme", "Wattch", "-derivedDataPath", work,
                  "-onlyUsePackageVersionsFromResolvedFile"]
        subprocess.run(common + ["-resolvePackageDependencies"], check=True)
        tools = next((derived / "SourcePackages/artifacts").rglob("bin/sign_update")).parent
        if args.self_test:
            seed = base64.b64encode(os.urandom(32)).decode()
            key = subprocess.check_output(["swift", "-e", """
                import Foundation
                import CryptoKit
                let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(base64Encoded: readLine()!)!)
                print(key.publicKey.rawRepresentation.base64EncodedString())
            """], text=True, input=seed).strip()
            options = ["--ed-key-file", "-"]
        else:
            seed = None
            options = ["--account", "Wattch"]
            key = subprocess.check_output([tools / "generate_keys", *options, "-p"], text=True).strip()
        if len(base64.b64decode(key, validate=True)) != 32:
            raise SystemExit("Invalid update public key")

        def sign(*arguments, expect_failure=False):
            result = subprocess.run([tools / "sign_update", *options, *arguments], input=seed,
                                    stdout=subprocess.PIPE, text=True, check=not expect_failure)
            if expect_failure and result.returncode == 0:
                raise SystemExit("Tampered data passed verification")
            return result.stdout.strip()

        if args.previous:
            sign("--verify", args.previous)
        marketing, _, suffix = label.partition("-")
        subprocess.run(common + ["-configuration", "Release", "-destination", "generic/platform=macOS",
                       "ARCHS=arm64 x86_64", "ONLY_ACTIVE_ARCH=NO", "CODE_SIGN_IDENTITY=-", "CODE_SIGN_STYLE=Manual",
                       "WATTCH_ADHOC_ENTITLEMENTS=App/AdHoc.entitlements",
                       f"MARKETING_VERSION={marketing}", f"CURRENT_PROJECT_VERSION={args.build}",
                       f"WATTCH_SUFFIX={'-' + suffix if suffix else ''}", f"WATTCH_UPDATE_PUBLIC_KEY={key}",
                       "-quiet", "build"], check=True)
        app = derived / "Build/Products/Release/Wattch.app"
        widget = app / "Contents/PlugIns/WattchWidget.appex"
        for bundle in (app, widget):
            info = plistlib.loads((bundle / "Contents/Info.plist").read_bytes())
            if info["CFBundleVersion"] != str(args.build) or info["CFBundleShortVersionString"] != marketing:
                raise SystemExit("Unexpected bundle version")
            binary = bundle / "Contents/MacOS" / info["CFBundleExecutable"]
            if not {"arm64", "x86_64"}.issubset(subprocess.check_output(["lipo", "-archs", binary], text=True).split()):
                raise SystemExit(f"Missing universal architecture: {binary}")
            linked = "Sparkle.framework" in subprocess.check_output(["otool", "-L", binary], text=True)
            if linked != (bundle == app):
                raise SystemExit("Sparkle must only be linked by the app")
            if bundle == app and (info["SUPublicEDKey"] != key or info["WattchVersion"] != label or
                                  info["CFBundleIdentifier"] != APP_ID or not info["SURequireSignedFeed"] or
                                  not info["SUVerifyUpdateBeforeExtraction"]):
                raise SystemExit("Unexpected updater configuration")
        subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
        archive = args.output / f"Wattch-{label}-universal.zip"
        stage = derived / "distribution"
        stage.mkdir()
        shutil.copy("LICENSE", stage)
        shutil.copy(tools.parent / "LICENSE", stage / "Sparkle-LICENSE")
        subprocess.run(["ditto", app, stage / app.name], check=True)
        subprocess.run(["ditto", "-c", "-k", stage, archive], check=True)
        signature = sign("-p", archive)
        sign("--verify", archive, signature)
        feed = args.output / "appcast.xml"
        appcast(label, args.build, archive, signature, args.previous).write(feed, encoding="utf-8", xml_declaration=True)
        sign(feed)
        sign("--verify", feed)
        if args.self_test:
            for path in (archive, feed):
                bad = derived / path.name
                data = path.read_bytes()
                bad.write_bytes(data.replace(b"Wattch", b"Edited", 1) if path == feed else data + b"tampered")
                sign("--verify", bad, *([signature] if path == archive else []), expect_failure=True)
            subprocess.run(["open", "-n", app], check=True)
            time.sleep(5)
            subprocess.run(["pgrep", "-x", "Wattch"], check=True)
            print("Disposable test only: launch passed; altered feed and archive rejected")
        print(hashlib.sha256(archive.read_bytes()).hexdigest(), archive)


if __name__ == "__main__":
    main()
