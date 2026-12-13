#!/bin/bash
#
# Builds the DocC documentation of SwiftSFTP, SwiftSFTPAVFoundation and SwiftSFTPEXIFKit as one static website.
#
#   ./build-docs.sh [output-directory] [extra swift-docc-plugin arguments]       (default directory: .build/docs)
#
# HOSTING_BASE_PATH is the path the site is served from; GitHub Pages serves it at /SwiftSFTP. Set it to an empty
# string to serve from the root of a domain, for example when previewing with `python3 -m http.server`.
#
# The EXIFKit trait is needed for the SwiftSFTPEXIFKit module to have any content. The native build system is
# needed because swift-docc-plugin's default one (swift-build) extracts the API of every header in the package's C
# targets, which includes headers of platforms other than the current one.

set -euo pipefail
cd "$(dirname "$0")"

OUTPUT="${1:-.build/docs}"
BASE_PATH="${HOSTING_BASE_PATH-SwiftSFTP}"

# Adds the swift-docc-plugin dependency to Package.swift; consumers of the package never see it.
export SWIFTSFTP_DOCS=1

mkdir -p "$OUTPUT"

swift package --build-system native --traits EXIFKit --allow-writing-to-directory "$OUTPUT" generate-documentation \
    --target SwiftSFTP \
    --target SwiftSFTPAVFoundation \
    --target SwiftSFTPEXIFKit \
    --enable-experimental-combined-documentation \
    --transform-for-static-hosting \
    --hosting-base-path "$BASE_PATH" \
    --output-path "$OUTPUT" \
    "${@:2}"

# The site has no page of its own at its root. Send visitors to the SwiftSFTP module, and keep the application shell as
# 404.html, so that GitHub Pages renders links to pages that don't exist in DocC's own "not found" page.
cp "$OUTPUT/index.html" "$OUTPUT/404.html"
cat > "$OUTPUT/index.html" <<'HTML'
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>SwiftSFTP Documentation</title>
<meta http-equiv="refresh" content="0; url=documentation/swiftsftp/">
<link rel="canonical" href="documentation/swiftsftp/">
</head>
<body>
<p><a href="documentation/swiftsftp/">SwiftSFTP Documentation</a></p>
</body>
</html>
HTML
