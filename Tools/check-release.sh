#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# Source release rehearsal. No account, upload, installation, or remote repository.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
python3 Tools/package.py
root="$(mktemp -d /private/tmp/RobinSource.XXXXXXXX)"
echo "Workspace: $root"
cleanup() {
  local result=$?
  if [[ $result == 0 && "$ROBIN_KEEP_TEST_OUTPUT" != 1 ]]; then
    rm -rf -- "$root"
  fi
}
export ROBIN_KEEP_TEST_OUTPUT="${ROBIN_KEEP_TEST_OUTPUT:-0}"
trap cleanup EXIT
name="$(python3 -B -c 'from Tools.package import ARCHIVE; print(ARCHIVE)')"
archive="$PWD/Build/Release/$name"
( cd Build/Release; shasum -a 256 -c "$name.sha256" )
unzip -q "$archive" -d "$root"
mkdir "$root/tmp"
mv "$root/Robin" "$root/Robin Source"
cd "$root/Robin Source"
export TMPDIR="$root/tmp/"
test ! -e Build
test ! -e Resources/WeekBackgrounds
test ! -e Resources/Christmas
test ! -e Skins
unset ROBIN_TEST_SKIN_FILE
test ! -e Tests/Fixtures
python3 -B Tools/test_distribution.py
echo "PASS offline distribution tests with simulated Apple responses"
python3 Tools/package.py
cmp "$archive" "Build/Release/$name"
echo "PASS clean re-export matches the source ZIP"
test -s "Start Here.html"
test -x "./Build Robin.command"
"./Build Robin.command" --check
"./Build Robin.command" --no-reveal
python3 Tools/package.py --check-app
./Tools/check-app.sh
./verify.sh -j 4
echo "PASS clean build, isolated app launch and relaunch, simulated regression suite"
