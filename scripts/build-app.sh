#!/bin/sh
set -eu

project_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$project_dir"

swift build -c release --arch x86_64 --product BS3Controller
swift build -c release --arch x86_64 --product BS3LoginHelper
x86_bin_dir=$(swift build -c release --arch x86_64 --show-bin-path)
swift build -c release --arch arm64 --product BS3Controller
swift build -c release --arch arm64 --product BS3LoginHelper
arm64_bin_dir=$(swift build -c release --arch arm64 --show-bin-path)
app_dir="$project_dir/dist/BS3 Controller.app"
helper_app_dir="$app_dir/Contents/Library/LoginItems/BS3 Controller Login Helper.app"
archive_path="$project_dir/dist/BS3-Controller-macOS.zip"

rm -rf "$app_dir"
rm -f "$archive_path"
mkdir -p \
    "$app_dir/Contents/MacOS" \
    "$app_dir/Contents/Resources" \
    "$helper_app_dir/Contents/MacOS"
lipo -create \
    "$x86_bin_dir/BS3Controller" \
    "$arm64_bin_dir/BS3Controller" \
    -output "$app_dir/Contents/MacOS/BS3Controller"
cp "$project_dir/Resources/Info.plist" "$app_dir/Contents/Info.plist"
cp "$project_dir/Resources/LoginHelper-Info.plist" "$helper_app_dir/Contents/Info.plist"
lipo -create \
    "$x86_bin_dir/BS3LoginHelper" \
    "$arm64_bin_dir/BS3LoginHelper" \
    -output "$helper_app_dir/Contents/MacOS/BS3LoginHelper"
chmod 755 "$app_dir/Contents/MacOS/BS3Controller"
chmod 755 "$helper_app_dir/Contents/MacOS/BS3LoginHelper"
codesign --force --sign - "$helper_app_dir"
codesign --force --deep --sign - "$app_dir"

ditto -c -k --sequesterRsrc --keepParent "$app_dir" "$archive_path"
echo "Built $app_dir"
