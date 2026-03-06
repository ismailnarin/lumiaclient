#!/bin/bash
set -e

ARCHIVE=$1
PLATFORM=$2   # "tvos" or "tvossim"
MINOS="15.0"
SDK="15.0"

echo "Patching archive: $ARCHIVE for platform=$PLATFORM minos=$MINOS sdk=$SDK"
OUTDIR="tmp_patch_$(basename $ARCHIVE .a)"
rm -rf "$OUTDIR"
mkdir -p "$OUTDIR"
cd "$OUTDIR"

ar x "../$ARCHIVE"

for obj in *.o; do
    [ -f "$obj" ] || continue

    # Remove the macOS build version (if present), then add the correct platform.
    # vtool uses lowercase platform strings: macos, tvos, tvossim, iossim, etc.
    xcrun vtool -remove-build-version macos \
        -output "${obj}.tmp" "${obj}" > /dev/null 2>&1 && mv "${obj}.tmp" "${obj}" || true

    xcrun vtool -set-build-version "$PLATFORM" "$MINOS" "$SDK" \
        -replace -output "${obj}.tmp" "${obj}" > /dev/null 2>&1 && mv "${obj}.tmp" "${obj}" || true
done

rm -f "../$ARCHIVE"
ar rc "../$ARCHIVE" *.o
ranlib "../$ARCHIVE"

cd ..
rm -rf "$OUTDIR"
echo "Done patching $ARCHIVE"
