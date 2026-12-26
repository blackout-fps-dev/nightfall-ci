#!/usr/bin/env bash
# Truckers build plumbing, run inside the unityci android image.
# Creates a fresh Unity project, adds glTFast (for the .glb / .gltf models),
# copies Assets/Truckers in, and runs TruckBuild.BuildApk.
set -o pipefail

# Second layer behind the workflow's own masking: if anything below echoes the environment
# (Unity prints the whole block when Gradle fails), the runner redacts these values.
[ -n "${UNITY_PASSWORD:-}" ] && echo "::add-mask::$UNITY_PASSWORD"
[ -n "${UNITY_EMAIL:-}" ] && echo "::add-mask::$UNITY_EMAIL"

UNITY=/opt/unity/Editor/Unity
PROJ=/work/Game
mkdir -p /work

echo "=== unity image ==="
$UNITY -version || true

echo "=== licence activation ==="
LC=$(find /opt/unity -name Unity.Licensing.Client -type f | head -1)
echo "licensing client: $LC"
set +e
timeout 240 "$LC" --activate-all --include-personal \
  --username "$UNITY_EMAIL" --password "$UNITY_PASSWORD" > /tmp/lic.log 2>&1
rc=$?
set -e
echo "activation exit $rc"
grep -aiE "success|activat|entitlement|error" /tmp/lic.log | head -10 || true

# A failed Gradle build makes Unity dump the entire environment into its log, so the licence
# credentials must be out of this shell before Unity is ever started. The licence is already
# activated at this point; nothing later needs them.
unset UNITY_EMAIL UNITY_PASSWORD UNITY_SERIAL UNITY_LICENSE
echo "licence credentials removed from the environment: ${UNITY_PASSWORD:+still set}${UNITY_PASSWORD:-clear}"

echo "=== step 1: new Unity project ==="
$UNITY -batchmode -nographics -quit -createProject "$PROJ" -logFile /work/create.log
echo "createProject exit $?"
ls -la "$PROJ" || true

echo "=== packages: glTFast for the models, ugui for the touch controls ==="
BUILTIN=/opt/unity/Editor/Data/Resources/PackageManager/BuiltInPackages
if [ -d "$BUILTIN/com.unity.ugui" ]; then
  rm -rf "$PROJ/Packages/com.unity.ugui"
  cp -r "$BUILTIN/com.unity.ugui" "$PROJ/Packages/com.unity.ugui"
  rm -rf "$PROJ/Packages/com.unity.ugui/Tests" "$PROJ/Packages/com.unity.ugui/Tests.meta"
fi
python3 - "$PROJ/Packages/manifest.json" <<'PY2'
import json, sys
p = sys.argv[1]
m = json.load(open(p))
deps = m.setdefault('dependencies', {})
deps['com.unity.ugui'] = 'file:com.unity.ugui'
deps['com.unity.cloud.gltfast'] = '6.0.1'
m['dependencies'] = dict(sorted(deps.items()))
json.dump(m, open(p, 'w'), indent=2)
print('manifest:', json.dumps(deps, indent=1))
PY2

echo "=== step 2: Active Input Handling = Both ==="
python3 - "$PROJ/ProjectSettings/ProjectSettings.asset" <<'PY'
import re, sys
p = sys.argv[1]
s = open(p, encoding='utf-8').read()
if 'activeInputHandler:' in s:
    s = re.sub(r'activeInputHandler: \d+', 'activeInputHandler: 2', s)
else:
    s = s.rstrip('\n') + '\n  activeInputHandler: 2\n'
open(p, 'w', encoding='utf-8').write(s)
PY
grep -n 'activeInputHandler' "$PROJ/ProjectSettings/ProjectSettings.asset" || echo "activeInputHandler line not found"

echo "=== step 3: copy the truck project assets ==="
mkdir -p "$PROJ/Assets"
cp -r /ci/src/Assets/Truckers "$PROJ/Assets/"
find "$PROJ/Assets" -type f | head -40
du -sh "$PROJ/Assets"
( cd /ci/src && git log -1 --format='source commit %H %ad' ) || true

echo "=== compile-only mode: stop here, the scripts have compiled ==="
MODE="${1:-full}"
if [ "$MODE" = "compile-only" ]; then
  set +e
  $UNITY -batchmode -nographics -projectPath "$PROJ" \
    -executeMethod TruckBuild.CompileCheck -buildTarget Android -quit \
    -logFile /work/compile.log
  code=$?
  set -e
  echo "COMPILE EXIT $code"
  grep -aE "error CS|Scripts have compiler errors|Compilation failed|TRUCKERS:" /work/compile.log | head -60 || true
  mkdir -p /ci/Builds
  cp /work/compile.log /ci/Builds/compile.log 2>/dev/null || true
  if [ $code -ne 0 ] || grep -qaE "error CS|Scripts have compiler errors" /work/compile.log; then
    echo "COMPILE FAILED"
    exit 1
  fi
  echo "COMPILE OK"
  exit 0
fi

echo "=== step 4: build the apk ==="
set +e
$UNITY -batchmode -nographics -projectPath "$PROJ" \
  -executeMethod TruckBuild.BuildApk -buildTarget Android -quit \
  -logFile /work/build.log
echo "UNITY EXIT $?"
set -e

echo "=== step 5: render the in-engine stills (Unity needs an X display for that) ==="
if ! command -v xvfb-run >/dev/null 2>&1; then
  echo "installing xvfb"
  (apt-get update -qq && apt-get install -y -qq xvfb) > /tmp/apt-xvfb.log 2>&1 || tail -5 /tmp/apt-xvfb.log
fi
command -v xvfb-run && echo "xvfb-run present" || echo "NO XVFB"
set +e
xvfb-run -a --server-args="-screen 0 1280x720x24" $UNITY -batchmode -projectPath "$PROJ" -executeMethod TruckBuild.RenderStillsOnly -quit -logFile /work/stills.log
echo "stills exit $?"
grep -aE "TRUCKERS:|GfxDevice|no graphics|Exception" /work/stills.log | tail -12 || true
cp /work/stills.log /ci/Builds/stills.log 2>/dev/null || true
set -e
ls -la /ci/Builds/*.png 2>/dev/null || echo "no stills written"

echo "=== compile errors, as they are ==="
grep -aE "error CS|Scripts have compiler errors|Compilation failed|Exception|TRUCKERS:" /work/build.log | head -100 || true

echo "=== package resolution problems ==="
grep -aiE "gltfast|package .*not found|cannot be found|Unable to resolve" /work/build.log | head -30 || true

mkdir -p /ci/Builds
if [ -f "$PROJ/Builds/Truckers.apk" ]; then
  cp "$PROJ/Builds/Truckers.apk" /ci/Builds/Truckers.apk
  echo "APK COPIED $(stat -c%s /ci/Builds/Truckers.apk) bytes"
else
  echo "NO APK WAS PRODUCED"
fi
cp /work/build.log /ci/Builds/unity-build.log 2>/dev/null || true

APKSIGNER=$(ls /opt/android-sdk/build-tools/*/apksigner 2>/dev/null | head -1 || true)
if [ -n "$APKSIGNER" ] && [ -f /ci/Builds/Truckers.apk ]; then
  "$APKSIGNER" verify --verbose --print-certs /ci/Builds/Truckers.apk 2>&1 | head -20 || true
fi

if grep -qaE "error CS|Scripts have compiler errors" /work/build.log; then echo "COMPILE FAILED"; exit 1; fi
if [ ! -f /ci/Builds/Truckers.apk ]; then echo "NO APK - see the log"; exit 1; fi
echo "BUILD OK"
