#!/bin/bash
# Double-click in Finder (or run: bash scripts/local-test.command) to build,
# self-test, diagnose and launch the current AI Dock source on this Mac.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
log="build/local-test.log"

{
  echo "AI Dock local test — $(date)"
  sw_vers
  echo "arch: $(uname -m)"
  echo "branch: $(git branch --show-current 2>/dev/null || echo unknown)"
  echo "commit: $(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
  echo
} | tee "$log"

if ! command -v swiftc >/dev/null 2>&1; then
  echo "Missing swiftc. Run: xcode-select --install" | tee -a "$log"
  exit 1
fi

# Quit an older copy first; the app keeps only one instance by bundle ID and
# would otherwise activate the old build instead of the one just compiled.
osascript -e 'tell application id "app.aidock.desktop" to quit' >/dev/null 2>&1 || true
sleep 1

echo "== build + self-test ==" | tee -a "$log"
bash build.sh 2>&1 | tee -a "$log"

echo "== diagnose (local only; may contain quota/usage details) ==" | tee -a "$log"
"build/AI Dock.app/Contents/MacOS/CodexCompanion" --diagnose 2>&1 | tee -a "$log"

echo "== launching build/AI Dock.app ==" | tee -a "$log"
open "build/AI Dock.app"

echo
echo "Done. Log: $PWD/$log"
echo "If macOS blocks the file, run: bash scripts/local-test.command"
