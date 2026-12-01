#!/usr/bin/env bash
set -euo pipefail

mode=$1
source_dir=$2
output_dir=$3
xcode_xip=${4:-}
mkdir -p /build "$output_dir"
swift --version
xtool --version
python3 "$source_dir/scripts/prepare-wsl-assets.py" \
    --ipa "$source_dir/.build/windows-tools/upstream-v0.1.18-resources.ipa" --output /build/main
cd /build/main
if [[ -n $xcode_xip ]]; then
    if [[ $(xtool sdk status) == 'Not installed' ]]; then
        xtool sdk install "$xcode_xip" --slim
    fi
fi
sdk_status=$(xtool sdk status)
printf 'Darwin SDK: %s\n' "$sdk_status"
if [[ $mode == prepare ]]; then exit 0; fi
if [[ $sdk_status == 'Not installed' ]]; then
    echo 'Supply the official Xcode 27.1 archive with -XcodeXip to install the iOS SDK.' >&2
    exit 2
fi

# SwiftPM evaluates Kanna's manifest on Linux. Point its libxml2 lookup at
# Apple's headers so that transitive includes use the same ABI as the linker.
sdk="$HOME/.config/xtool/darwin.xtoolsdk/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk"
xml_headers="$sdk/usr/include/libxml2"
xml_version=$(awk -F'"' '/^#define LIBXML_DOTTED_VERSION / { print $2; exit }' "$xml_headers/libxml/xmlversion.h")
mkdir -p /build/pkgconfig
cat > /build/pkgconfig/libxml-2.0.pc <<EOF
Name: libxml2
Description: libxml2 from the iPhoneOS SDK
Version: $xml_version
Cflags: -I$xml_headers
Libs: -lxml2
EOF
# The remote ZIP package queries zlib. The host's .pc adds an x86_64 Linux
# search path ahead of the Apple SDK, yielding ELF inputs to ld64.lld.
zlib_version=$(awk -F'"' '/^#define ZLIB_VERSION / { print $2; exit }' "$sdk/usr/include/zlib.h")
cat > /build/pkgconfig/zlib.pc <<EOF
Name: zlib
Description: zlib from the iPhoneOS SDK
Version: $zlib_version
Libs: -lz
EOF
export PKG_CONFIG_PATH=/build/pkgconfig PKG_CONFIG_LIBDIR=/build/pkgconfig
xtool dev build --scheme Legado -c release
stage=$(mktemp -d /build/legado-package.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/Payload"
mv xtool/Legado.app "$stage/Payload/"
python3 - "$stage/Payload/Legado.app" <<'PY'
from pathlib import Path
import plistlib
import sys

# SwiftPM applies resource seals to its data-only bundles. The distributable
# is unsigned and will be signed for the device by the installer's tool.
app = Path(sys.argv[1])
for seal in app.glob("*.bundle/_CodeSignature"):
    info = plistlib.loads((seal.parent / "Info.plist").read_bytes())
    if info.get("CFBundlePackageType") != "BNDL" or "CFBundleExecutable" in info:
        sys.exit(f"Unexpected executable resource bundle: {seal.parent.name}")
    (seal / "CodeResources").unlink()
    seal.rmdir()
PY
ipa="$stage/legado.ipa"
(cd "$stage" && zip -qry "$ipa" Payload)
unzip -tq "$ipa"
python3 - "$ipa" <<'PY'
import plistlib
import sys
from zipfile import ZipFile

app = "Payload/Legado.app/"
with ZipFile(sys.argv[1]) as package:
    info = plistlib.loads(package.read(app + "Info.plist"))
    if (info["CFBundleIdentifier"] != "com.epiboly.legado"
            or info["CFBundleSupportedPlatforms"] != ["iPhoneOS"]):
        sys.exit("Unexpected bundle identifier or device platform")
    if any("_CodeSignature" in name.split("/") or name.endswith("embedded.mobileprovision")
           for name in package.namelist()):
        sys.exit("Unexpected signing resources in the unsigned IPA")
    for name in ("Legado", "Assets.car", "AppIcon60x60@2x.png", "AppIcon76x76@2x~ipad.png",
                 "ReadiumZIPFoundation_ReadiumZIPFoundation.bundle/PrivacyInfo.xcprivacy"):
        if package.getinfo(app + name).file_size == 0:
            sys.exit(f"Empty file in IPA: {name}")
    print(f"Legado {info['CFBundleShortVersionString']} ({info['CFBundleVersion']})")
PY
executable="$stage/Payload/Legado.app/Legado"
headers="$stage/headers"
artifact=$(mktemp "$output_dir/.legado-ipa.XXXXXXXX")
trap 'rm -rf "$stage"; rm -f "$artifact"' EXIT
llvm-objdump --macho --private-headers "$executable" > "$headers"
grep -Eq 'ARM64[[:space:]]' "$headers"
grep -Eiq 'platform[[:space:]]+(IOS|2)$' "$headers"
if grep -q 'LC_CODE_SIGNATURE' "$headers"; then
    echo 'The app executable still carries a code signature' >&2
    exit 1
fi
cp "$ipa" "$artifact"
mv -f "$artifact" "$output_dir/legado-ios-wsl-unsigned.ipa"
