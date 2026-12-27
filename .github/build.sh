#!/usr/bin/env bash
# NIGHTFALL build plumbing, run inside the unityci android image.
# It follows Mohammed's steps literally: new Unity project, Active Input Handling = Both,
# drop Assets/BattlefieldFPS in, run his menu item, add the scene, build an Android APK.
# Nothing under Assets/BattlefieldFPS is edited here.
set -o pipefail

UNITY=/opt/unity/Editor/Unity
PROJ=/work/Game
mkdir -p /work

echo "=== unity image ==="
$UNITY -version || true

echo "=== licence activation (personal, same route as the RAHMA builds) ==="
LC=$(find /opt/unity -name Unity.Licensing.Client -type f | head -1)
echo "licensing client: $LC"
set +e
timeout 240 "$LC" --activate-all --include-personal \
  --username "$UNITY_EMAIL" --password "$UNITY_PASSWORD" > /tmp/lic.log 2>&1
rc=$?
set -e
echo "activation exit $rc"
grep -aiE "success|activat|entitlement|error" /tmp/lic.log | head -10 || true
if [ "$rc" != "0" ] && ! grep -qiE "success|activated" /tmp/lic.log; then
  echo "ACTIVATION DID NOT CONFIRM - carrying on, Unity will say so if the licence is missing"
fi

echo "=== release keystore ==="
mkdir -p /work/keys
if [ -n "${NIGHTFALL_KEYSTORE_B64:-}" ]; then
  printf '%s' "$NIGHTFALL_KEYSTORE_B64" | base64 -d > /work/keys/nightfall.jks
  # the store password and the alias reach Unity through files on disk, never the environment
  printf '%s' "$NIGHTFALL_KEYSTORE_PASS" > /work/keys/pass.txt
  chmod 600 /work/keys/pass.txt
  export NIGHTFALL_KEYSTORE=/work/keys/nightfall.jks
  KEYTOOL=$(command -v keytool 2>/dev/null || ls /usr/lib/jvm/*/bin/keytool 2>/dev/null | head -1 || true)
  if [ -z "$KEYTOOL" ]; then
    KEYTOOL=$(ls /opt/unity/editors/*/Editor/Data/PlaybackEngines/AndroidPlayer/OpenJDK/bin/keytool 2>/dev/null | head -1 || true)
  fi
  if [ -n "$KEYTOOL" ] && [ -x "$KEYTOOL" ]; then
    "$KEYTOOL" -list -keystore /work/keys/nightfall.jks -storepass "$(cat /work/keys/pass.txt)" 2>/dev/null \
      | grep -m1 -i "PrivateKeyEntry" | sed 's/,.*//' | tr -d '[:space:]' > /work/keys/alias.txt || true
  fi
  echo "keystore written: $(stat -c%s /work/keys/nightfall.jks) bytes, alias=$(cat /work/keys/alias.txt 2>/dev/null)"
else
  echo "NO KEYSTORE SECRET - the debug key would be used"
fi

echo "=== step 1: new Unity project ==="
$UNITY -batchmode -nographics -quit -createProject "$PROJ" -logFile /work/create.log
echo "createProject exit $?"
ls -la "$PROJ" || true

echo "=== packages: the Unity 3D template ships uGUI (HUD + touch buttons need it) ==="
ls "$PROJ/Packages" || true
cat "$PROJ/Packages/manifest.json" || true
BUILTIN=/opt/unity/Editor/Data/Resources/PackageManager/BuiltInPackages
ls "$BUILTIN" | head -30 || true
if [ -d "$BUILTIN/com.unity.ugui" ]; then
  rm -rf "$PROJ/Packages/com.unity.ugui"
  cp -r "$BUILTIN/com.unity.ugui" "$PROJ/Packages/com.unity.ugui"
  # the package ships its own NUnit test assemblies; without the test framework they break the compile
  rm -rf "$PROJ/Packages/com.unity.ugui/Tests" "$PROJ/Packages/com.unity.ugui/Tests.meta"
  python3 - "$PROJ/Packages/manifest.json" <<'PY2'
import json, sys
p = sys.argv[1]
m = json.load(open(p))
deps = m.setdefault('dependencies', {})
deps['com.unity.ugui'] = 'file:com.unity.ugui'
m['dependencies'] = dict(sorted(deps.items()))
json.dump(m, open(p, 'w'), indent=2)
print('manifest now has ugui:', deps['com.unity.ugui'])
PY2
else
  echo "com.unity.ugui NOT FOUND in the image built-in packages"
fi
grep -n 'ugui\|modules.ui' "$PROJ/Packages/manifest.json" || true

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

echo "=== step 3: copy Assets/BattlefieldFPS (unmodified) ==="
mkdir -p "$PROJ/Assets"
cp -r /ci/src/Assets/BattlefieldFPS "$PROJ/Assets/"
cp -r /ci/src/Assets/CI "$PROJ/Assets/"
if [ -d /ci/src/Assets/NightfallAddons ]; then cp -r /ci/src/Assets/NightfallAddons "$PROJ/Assets/"; fi
if [ -d /ci/ci-addons ]; then mkdir -p "$PROJ/Assets/Editor/CIAddons" && cp /ci/ci-addons/*.cs "$PROJ/Assets/Editor/CIAddons/"; fi  # an "Editor" folder, so the UnityEditor APIs compile
if [ -d /ci/mapassets ]; then mkdir -p "$PROJ/Assets/MapSource"; cp -r /ci/mapassets/* "$PROJ/Assets/MapSource/"; echo "map assets copied: $(du -sh "$PROJ/Assets/MapSource" | cut -f1)"; fi
find "$PROJ/Assets" -name '*.cs' | wc -l
( cd /ci/src && git log -1 --format='source commit %H %ad' ) || true

echo "=== asset store package, if one was supplied ==="
if [ -n "${ASSET_PACKAGE:-}" ] && [ -f "$ASSET_PACKAGE" ]; then
  echo "importing $ASSET_PACKAGE ($(stat -c%s "$ASSET_PACKAGE") bytes)"
  $UNITY -batchmode -nographics -projectPath "$PROJ" -importPackage "$ASSET_PACKAGE" -quit -logFile /work/import.log
  echo "import exit $?"
  grep -aE "error|Error|imported|Import" /work/import.log | tail -20 || true
  echo "=== mobile budget pass on the imported textures and meshes ==="
  $UNITY -batchmode -nographics -projectPath "$PROJ" -executeMethod MapAssets.CompressImported -quit -logFile /work/mapassets.log
  grep -a "MAPASSETS" /work/mapassets.log | tail -5 || true
  $UNITY -batchmode -nographics -projectPath "$PROJ" -executeMethod MapAssets.Inventory -quit -logFile /work/mapinv.log
  grep -a "NIGHTFALL-INVENTORY" /work/mapinv.log | tail -3 || true
else
  echo "no asset package supplied"
fi

echo "=== inventory of what the package brought in ==="
if [ -n "${ASSET_PACKAGE:-}" ] && [ -f "$ASSET_PACKAGE" ]; then
  $UNITY -batchmode -nographics -projectPath "$PROJ" \
    -executeMethod MapAssets.Inventory -quit -logFile /work/inventory.log
  echo "inventory exit $?"
  grep -a "NIGHTFALL-INVENTORY" /work/inventory.log | head -120 || true
fi

echo "=== warm-up sessions: let Unity import the downloaded fbx files before the real build ==="
# CharacterSetup is [InitializeOnLoad]: in the first session it downloads the fbx files, but the
# importer is not available yet inside that same run, so the soldier prefab came out empty. Two
# short extra sessions give Unity the startup import it needs before the real build looks for it.
for warm in 1 2; do
  $UNITY -batchmode -nographics -projectPath "$PROJ" -quit -logFile "/work/warm$warm.log" || true
  echo "warm session $warm: $(grep -ac NFSKIN "/work/warm$warm.log" 2>/dev/null || echo 0) NFSKIN lines"
  grep -a "NFSKIN" "/work/warm$warm.log" 2>/dev/null | tail -4 || true
  if [ -f "$PROJ/Assets/Resources/NightfallSoldier.prefab" ]; then echo "warm session $warm: soldier prefab exists"; fi
done

echo "=== steps 4-5: run the menu item, add the scene, build the APK ==="
# Unity dumps the whole environment into the build log when a gradle build fails,
# which would print these three values. They are not needed after this point:
# the licence is already activated and the keystore is already on disk.
unset NIGHTFALL_KEYSTORE_B64 NIGHTFALL_KEYSTORE_PASS UNITY_PASSWORD UNITY_EMAIL || true
echo "secrets removed from the environment: $(env | grep -c 'NIGHTFALL_KEYSTORE\|UNITY_PASSWORD' || true) left"
if [ "${MAP:-}" = "factory" ]; then METHOD=MapBuild.BuildApkWithMap; else METHOD=NightfallBuild.BuildApk; fi
echo "=== build method: $METHOD ==="
set +e
$UNITY -batchmode -nographics -projectPath "$PROJ" \
  -executeMethod "$METHOD" -buildTarget Android -quit \
  -logFile /work/build.log
echo "UNITY EXIT $?"
set -e

echo "=== compile / build errors, as they are ==="
grep -aE "error CS|warning CS|Scripts have compiler errors|Compilation failed|Exception|NIGHTFALL:" /work/build.log | head -80 || true

echo "=== result ==="
grep -a "NIGHTFALL:" /work/build.log | tail -20 || true
ls -la "$PROJ/Builds" 2>/dev/null || true
if [ -f "$PROJ/Builds/Nightfall.apk" ]; then
  cp "$PROJ/Builds/Nightfall.apk" /ci/Builds/Nightfall.apk 2>/dev/null || { mkdir -p /ci/Builds && cp "$PROJ/Builds/Nightfall.apk" /ci/Builds/Nightfall.apk; }
  echo "APK COPIED $(stat -c%s /ci/Builds/Nightfall.apk) bytes"
else
  echo "NO APK WAS PRODUCED"
fi
echo "=== signature, as apksigner sees it ==="
APKSIGNER=$(ls /opt/android-sdk/build-tools/*/apksigner 2>/dev/null | head -1 || true)
AAPT=$(ls /opt/android-sdk/build-tools/*/aapt2 2>/dev/null | head -1 || true)
if [ -n "$APKSIGNER" ] && [ -f /ci/Builds/Nightfall.apk ]; then
  "$APKSIGNER" verify --verbose --print-certs /ci/Builds/Nightfall.apk 2>&1 | head -25
else
  echo "apksigner not found at $APKSIGNER"
fi
if [ -n "$AAPT" ] && [ -f /ci/Builds/Nightfall.apk ]; then
  "$AAPT" dump badging /ci/Builds/Nightfall.apk 2>/dev/null | head -3
fi

mkdir -p /ci/Builds
cp /work/build.log /ci/Builds/unity-build.log 2>/dev/null || true
cp /work/create.log /ci/Builds/unity-create.log 2>/dev/null || true
if grep -qaE "error CS|Scripts have compiler errors" /work/build.log; then echo "COMPILE FAILED"; exit 1; fi
if [ ! -f /ci/Builds/Nightfall.apk ]; then echo "NO APK - see the log"; exit 1; fi
echo "BUILD OK"
