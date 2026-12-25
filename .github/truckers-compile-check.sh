#!/usr/bin/env bash
# Compile-only pass: open the project in batch mode and quit. If any script fails to
# compile, Unity cannot find the entry point and exits non-zero, so a C# error costs
# about two minutes instead of a full APK build.
set -uo pipefail
UNITY=/opt/unity/Editor/Unity
SRC=/ci/src
LOG=/ci/Builds/compile.log
mkdir -p /ci/Builds

echo "=== compile check ==="
"$UNITY" -quit -batchmode -nographics -projectPath "$SRC" -logFile "$LOG" \
  -executeMethod TruckBuild.CompileCheck
code=$?
echo "unity exit $code"
if [ $code -ne 0 ]; then
  echo "COMPILE FAILED"
  grep -aE "error CS|Compilation failed|Scripts have compiler errors" "$LOG" | head -40 || tail -40 "$LOG"
  exit 1
fi
echo "COMPILE OK"
