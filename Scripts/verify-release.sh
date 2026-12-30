#!/bin/bash
# Check an existing signed archive locally. No upload or changes to signing.
set -euo pipefail
[[ $# == 1 ]] || { echo 'Usage: Scripts/verify-release.sh /path/to/Swaram.xcarchive' >&2; exit 2; }
archive="$(cd "$1" && pwd)"
cd "$(dirname "$0")/.."
python3 Scripts/check-project.py --archive "$archive"
app="$archive/Products/Applications/Swaram.app"
codesign --verify --deep --strict --verbose=2 "$app"
team="$(codesign -dvv "$app" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
[[ "$team" =~ ^[A-Z0-9]{10}$ ]] || { echo 'No Apple signing team found.' >&2; exit 1; }
[[ -s "$archive/dSYMs/Swaram.app.dSYM/Contents/Resources/DWARF/Swaram" ]] ||
  { echo 'Expected the Swaram dSYM in the archive.' >&2; exit 1; }
python3 Scripts/site.py --live
echo "Signed archive and live pages checked. Verify the team, generate a privacy report and run Validate App in Organizer."
