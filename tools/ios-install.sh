#!/bin/sh
# Usage: ios-install.sh <project> <build directory> <python> <device UDID or ""> [xcodebuild authentication options...]
# Builds the app in Release, signed for development, and installs it with pymobiledevice3 on the iPhone, plugged in or on the same Wi-Fi.
set -eu

project=$1
build=$2
python=$3
device=$4
shift 4

if ! "$python" -c 'import pymobiledevice3'; then
    echo "$python cannot load pymobiledevice3: install it, or set PYTHON in local.mk to the Python that has it." >&2
    exit 1
fi

xcodebuild -quiet -project "$project" -scheme Roneograph -configuration Release -destination 'generic/platform=iOS' \
    -derivedDataPath "$build" -allowProvisioningUpdates -allowProvisioningDeviceRegistration "$@" build
if ! "$python" -m pymobiledevice3 apps install ${device:+--udid "$device"} "$build/Build/Products/Release-iphoneos/Roneograph.app" >"$build/install.log" 2>&1; then
    tail -5 "$build/install.log" >&2
    echo "Cannot install on the iPhone: unlock it and keep it on the same Wi-Fi, or plug it in." >&2
    exit 1
fi
echo "Installed on the iPhone."
