#!/bin/bash
set -e
export CGO_ENABLED=1
SDK_PATH=$(xcrun --sdk appletvsimulator --show-sdk-path)
CC_PATH=$(xcrun --sdk appletvsimulator --find clang)

echo "Building tvOS Simulator (arm64)..."
export CC="$CC_PATH -isysroot $SDK_PATH -arch arm64 -target arm64-apple-tvos15.0-simulator"
env CGO_CFLAGS="-fembed-bitcode" GOOS=ios GOARCH=arm64 go build -a -buildmode=c-archive -tags tvos,ios,nosqlite -o libengine_tvossim_arm64.a engine.go
./patch_archive.sh libengine_tvossim_arm64.a tvossim

echo "Building tvOS Simulator (x86_64)..."
export CC="$CC_PATH -isysroot $SDK_PATH -arch x86_64 -target x86_64-apple-tvos15.0-simulator"
env CGO_CFLAGS="-fembed-bitcode" GOOS=ios GOARCH=amd64 go build -a -buildmode=c-archive -tags tvos,ios,nosqlite -o libengine_tvossim_x86_64.a engine.go
./patch_archive.sh libengine_tvossim_x86_64.a tvossim

echo "Lipo..."
rm -f libengine_tvossim.a
lipo -create -output libengine_tvossim.a libengine_tvossim_arm64.a libengine_tvossim_x86_64.a
cp libengine_tvossim_arm64.h libengine_tvossim.h

echo "Done Simulator!"
