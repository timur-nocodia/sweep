#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CATALOG="$ROOT/Localization/Localizable.xcstrings"
OUT="$ROOT/Sources/SweepUI/Resources"
xcrun xcstringstool compile "$CATALOG" -o "$OUT"
echo "compiled $CATALOG -> $OUT/{en,ru}.lproj"
