#!/bin/bash
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$DIR"

echo "🧪 Running security and unit tests..."
./Scripts/test_security.sh

echo "🔨 Verifying application build..."
./Scripts/build.sh

echo "🔍 Running security and secret scan..."
python3 Scripts/security_scan.py

echo "✅ All verification checks passed!"
