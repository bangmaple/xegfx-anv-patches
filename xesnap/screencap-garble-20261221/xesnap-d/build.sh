#!/bin/bash
# Rebuild xesnap.dylib from src/xesnap.m (no sudo, no GPU work). Output: ./xesnap.dylib (ad-hoc signed, x86_64, min macOS 12).
set -euo pipefail
cd "$(dirname "$0")"
clang -arch x86_64 -dynamiclib -fobjc-arc -O2 -Wall -mmacosx-version-min=12.0 -install_name /Library/GPUBundles/xemtl/xesnap.dylib \
  -framework Foundation -framework Metal -framework IOKit -framework IOSurface -o xesnap.dylib src/xesnap.m
codesign --force -s - xesnap.dylib
codesign -v xesnap.dylib && shasum -a 256 xesnap.dylib
