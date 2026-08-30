#!/bin/sh
set -eu

project_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$project_dir"

swift build -c release --arch x86_64 --product BS3Controller
x86_bin_dir=$(swift build -c release --arch x86_64 --show-bin-path)
swift build -c release --arch arm64 --product BS3Controller
arm64_bin_dir=$(swift build -c release --arch arm64 --show-bin-path)
app_dir="$project_dir/dist/BS3 Controller.app"
archive_path="$project_dir/dist/BS3-Controller-macOS.zip"

rm -rf "$app_dir"
rm -f "$archive_path"
mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources"
lipo -create \
    "$x86_bin_dir/BS3Controller" \
    "$arm64_bin_dir/BS3Controller" \
    -output "$app_dir/Contents/MacOS/BS3Controller"
cp "$project_dir/Resources/Info.plist" "$app_dir/Contents/Info.plist"
chmod 755 "$app_dir/Contents/MacOS/BS3Controller"
codesign --force --deep --sign - "$app_dir"

ditto -c -k --sequesterRsrc --keepParent "$app_dir" "$archive_path"
echo "Built $app_dir"
