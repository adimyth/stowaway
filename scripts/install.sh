#!/bin/bash
# Builds, signs and installs ExpoScribe on a connected iPhone from the command line.
#   scripts/install.sh
# Needs: an Apple Account signed in at Xcode > Settings > Accounts, the iPhone connected and unlocked with
# Settings > Privacy & Security > Developer Mode on, and `brew install xcodegen ideviceinstaller`.
#
# Why not Xcode's Run button or devicectl: both need Xcode's developer disk image mounted on the phone, and
# Xcode 16.0's image has no variant for an iPhone 17. ideviceinstaller talks to the phone's install service
# directly and needs no disk image. With a newer Xcode, opening the project and pressing Run works as well.
#
# The team id and bundle identifier are in Local.xcconfig (copy Local.xcconfig.example). A free team's profile
# lasts 7 days: run this again to renew.
set -euo pipefail
cd "$(dirname "$0")/.."
if [ -z "$(idevice_id -l 2>/dev/null)" ]; then
    echo "No iPhone found. Connect it by cable, unlock it and tap Trust." >&2
    exit 1
fi
BUILD="${TMPDIR:-/tmp}/exposcribe-build"
xcodegen generate
xcodebuild -project ExpoScribe.xcodeproj -target ExpoScribe -configuration Release -sdk iphoneos \
    -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
    SYMROOT="$BUILD/sym" OBJROOT="$BUILD/obj" build
ideviceinstaller install "$BUILD/sym/Release-iphoneos/ExpoScribe.app"
echo "Installed. On the iPhone, the first time: Settings > General > VPN & Device Management > trust the developer."
