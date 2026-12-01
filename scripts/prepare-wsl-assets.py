#!/usr/bin/env python3
"""Prepare a separate Legado Xcode project for a WSL build without actool."""

import argparse
import hashlib
import io
import json
from pathlib import Path
import plistlib
import re
import shutil
import zipfile


RELEASE = "upstream-v0.1.18-build33"
# GitHub Releases digest of Aminark/legado-ios's unsigned IPA.
IPA_SHA256 = "e63a7a9a5e7ed99424456a08d527d63579f4051f37cfa9c16f3c49bc273d94bf"
# App/Assets.xcassets in the upstream v0.1.18 release. Paths and contents both participate.
CATALOG_SHA256 = "52bc7779d5d689b92e71ff6d19e9e18219992186a0b14ef6b4fa2e9b64c9e2a7"
ASSETS = ("Assets.car", "AppIcon60x60@2x.png", "AppIcon76x76@2x~ipad.png")
ZIP_PRIVACY_BUNDLE = "ReadiumZIPFoundation_ReadiumZIPFoundation.bundle"
APP_RESOURCES = (*ASSETS, ZIP_PRIVACY_BUNDLE)
ICON_KEYS = ("CFBundleIcons", "CFBundleIcons~ipad")
PROJECT = "Legado.xcodeproj"
ZIP_PACKAGE = "LegadoZIPFoundation"


def verify_catalog(directory):
    digest = hashlib.sha256()
    for path in sorted(directory.rglob("*"), key=lambda p: p.relative_to(directory).as_posix()):
        if path.is_symlink():
            raise ValueError(f"Unexpected symlink in app asset catalog: {path}")
        if not path.is_file():
            continue
        data = path.read_bytes()
        if path.suffix == ".json":
            data = data.replace(b"\r\n", b"\n")
        digest.update(path.relative_to(directory).as_posix().encode() + b"\0" + hashlib.sha256(data).digest())
    if digest.hexdigest() != CATALOG_SHA256:
        raise ValueError(f"App/Assets.xcassets has changed since {RELEASE}; these precompiled assets do not match")


def project_with_assets(project):
    # Expand the catalog's four existing PBX entries in place, preserving the
    # group and the app target's Resources phase. Generic files are copied as-is.
    old_build = "A10000000000000000000020"
    old_ref = "A20000000000000000000027"
    lines = []
    expanded = 0
    for line in project.splitlines(keepends=True):
        if "/* Assets.xcassets" not in line:
            lines.append(line)
            continue
        expanded += 1
        for i, name in enumerate(APP_RESOURCES):
            updated = line.replace(old_build, f"CACE1000000000000000000{i}")
            updated = updated.replace(old_ref, f"CACE2000000000000000000{i}")
            updated = updated.replace("/* Assets.xcassets", f"/* {name}")
            if "isa = PBXFileReference;" in updated:
                file_type = "folder" if name == ZIP_PRIVACY_BUNDLE else "file"
                updated = updated.replace(
                    'lastKnownFileType = folder.assetcatalog; path = Assets.xcassets; sourceTree = "<group>";',
                    f'explicitFileType = {file_type}; path = "WSLAssets/{name}"; sourceTree = SOURCE_ROOT;',
                )
            lines.append(updated)
    project = "".join(lines)
    info = "INFOPLIST_FILE = App/Info.plist;"
    icon = "ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;"
    if (expanded != 4 or "Assets.xcassets" in project or "folder.assetcatalog" in project
            or project.count(info) != 2 or project.count(icon) != 2):
        raise ValueError("The app's resource or Info.plist configuration has changed; review the WSL project mapping")
    for i, name in enumerate(APP_RESOURCES):
        if (project.count(f"CACE1000000000000000000{i}") != 2 or project.count(f"CACE2000000000000000000{i}") != 3
                or project.count(f'path = "WSLAssets/{name}"') != 1):
            raise ValueError(f"Incomplete project references for {name}")
    # xtool resolves each target's product by walking the project groups. Xcode
    # also accepts targets whose .xctest reference exists only in the object table.
    products = re.search(r"/\* Products \*/ = \{\s*isa = PBXGroup;\s*children = \(([^)]*)\)", project)
    if not products:
        raise ValueError("The project's Products group could not be located")
    targets = re.findall(r"\bproductReference = ([A-F0-9]{24})\b", project)
    missing = [ref for ref in targets if ref not in products[1]]
    entries = "".join(f"\n\t\t\t\t{ref}," for ref in missing)
    project = project[:products.start(1)] + entries + project[products.start(1):]
    # ld64.lld normally adds an ad-hoc signature even for an unsigned build.
    # The iOS voice libraries are static XCFrameworks; the app links their
    # device slices and does not need executable framework bundles in its IPA.
    unsigned = ("CODE_SIGNING_ALLOWED = NO;\n\t\t\t\tCODE_SIGNING_REQUIRED = NO;\n"
                "\t\t\t\tPACKAGE_SKIP_AUTO_EMBEDDING_STATIC_BINARY_FRAMEWORKS = YES;")
    project = project.replace(info, "INFOPLIST_FILE = WSLAssets/Info.plist;").replace(icon, unsigned)
    project, count = re.subn(r'(OTHER_LDFLAGS = "\$\(inherited\) [^"\n]+)";',
                             r'\1 -Wl,-no_adhoc_codesign";', project)
    if count != 2:
        raise ValueError("Review the app target's linker flags for unsigned builds")
    return project


def prepare_zip_package(source, output, project):
    package = source / "Vendor" / ZIP_PACKAGE
    manifest = (package / "Package.swift").read_text(encoding="utf-8")
    # SwiftPM evaluates manifests on the Linux host. The app targets iOS, whose
    # Compression framework replaces the CZLib system target on Apple platforms.
    manifest, matches = re.subn(
        r"^#if canImport\(Compression\)\n(.*?)^#else\n.*?^#endif\n",
        r"\1", manifest, flags=re.MULTILINE | re.DOTALL,
    )
    reference = f"relativePath = Vendor/{ZIP_PACKAGE};"
    if matches != 1 or project.count(reference) != 1:
        raise ValueError("Review the vendored ZIPFoundation package and its Xcode reference")
    staged = output / "WSLVendor" / ZIP_PACKAGE
    staged.mkdir(parents=True, exist_ok=True)
    shutil.copytree(package / "Sources", staged / "Sources", dirs_exist_ok=True)
    (staged / "Package.swift").write_text(manifest, encoding="utf-8")
    return project.replace(reference, f"relativePath = WSLVendor/{ZIP_PACKAGE};")


def prepare(ipa, output):
    source = Path(__file__).resolve().parents[1]
    output = output.resolve()
    if (source.is_relative_to(output) or
            (output.is_relative_to(source) and not output.is_relative_to(source / ".build")) or
            output == source / ".build"):
        raise ValueError("Choose a dedicated output directory outside the checkout or below its .build directory")
    marker = output / ".legado-wsl-assets"
    if output.exists() and any(output.iterdir()) and not marker.is_file():
        raise ValueError(f"Output directory is in use: {output}. Choose an empty directory for the WSL project")

    verify_catalog(source / "App/Assets.xcassets")
    project = project_with_assets((source / PROJECT / "project.pbxproj").read_text(encoding="utf-8"))
    archive = ipa.read_bytes()
    if hashlib.sha256(archive).hexdigest() != IPA_SHA256:
        raise ValueError(f"IPA checksum does not match the published {RELEASE} unsigned IPA")
    app = "Payload/Legado.app/"
    with zipfile.ZipFile(io.BytesIO(archive)) as package:
        assets = {name: package.read(app + name) for name in ASSETS}
        # The pinned Readium ZIP package omits its privacy resource when its
        # manifest is evaluated on Linux. Restore that package's Apple bundle.
        lock = source / PROJECT / "project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
        pins = json.loads(lock.read_bytes())["pins"]
        if not any(p["location"] == "https://github.com/readium/ZIPFoundation.git"
                   and p["state"]["revision"] == "adb49c8bfe060cc187370b12fa081012a6440b86" for p in pins):
            raise ValueError("Review the privacy bundle for the updated Readium ZIP dependency")
        for filename in ("Info.plist", "PrivacyInfo.xcprivacy"):
            key = f"{ZIP_PRIVACY_BUNDLE}/{filename}"
            assets[key] = package.read(app + key)
        release_info = plistlib.loads(package.read(app + "Info.plist"))
    info = plistlib.loads((source / "App/Info.plist").read_bytes())
    info.update({key: release_info[key] for key in ICON_KEYS})

    output.mkdir(parents=True, exist_ok=True)
    marker.write_text(RELEASE + "\n", encoding="utf-8")
    for directory in ("App", "Sources", "Vendor", "Tests", "scripts"):
        link = output / directory
        target = source / directory
        if link.is_symlink() and link.resolve() == target:
            continue
        link.symlink_to(target, target_is_directory=True)

    project = prepare_zip_package(source, output, project)
    target_project = output / PROJECT
    target_project.mkdir(exist_ok=True)
    for folder in ("project.xcworkspace/xcshareddata", "xcshareddata"):
        shutil.copytree(source / PROJECT / folder, target_project / folder, dirs_exist_ok=True)
    (target_project / "project.pbxproj").write_text(project, encoding="utf-8")
    resources = output / "WSLAssets"
    resources.mkdir(exist_ok=True)
    (resources / ZIP_PRIVACY_BUNDLE).mkdir(exist_ok=True)
    for name, data in assets.items():
        (resources / name).write_bytes(data)
    (resources / "Info.plist").write_bytes(plistlib.dumps(info, sort_keys=False))
    return target_project


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ipa", type=Path, required=True, help=f"Published unsigned {RELEASE} IPA")
    parser.add_argument("--output", type=Path, required=True, help="Dedicated WSL project directory, e.g. /build/project")
    args = parser.parse_args()
    try:
        print(prepare(args.ipa, args.output))
    except (OSError, ValueError, zipfile.BadZipFile) as exc:
        parser.exit(1, f"{parser.prog}: {exc}\n")
