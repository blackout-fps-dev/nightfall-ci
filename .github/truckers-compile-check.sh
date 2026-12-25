#!/usr/bin/env bash
# Compile-only CI pass. Runs the same project creation and asset copy as a real build,
# then opens the project in batch mode and quits, which is enough for Unity to compile
# every script. A C# error then costs about two minutes instead of a full build.
set -uo pipefail
exec bash /ci/.github/truckers-build.sh compile-only
