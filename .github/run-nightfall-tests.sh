#!/usr/bin/env bash
# Runs inside the unityci editor container: activates the personal licence, creates a project, drops
# NIGHTFALL's scripts in, adds the Unity Test Framework, runs the EditMode and PlayMode suites and
# writes NUnit XML plus a summary. It exits non-zero when no XML was produced, so a run that tested
# nothing can never show up as a pass.
set -uo pipefail

LOG=/ci/out/logs
RES=/ci/out/results
PROJ=/ci/project
REPORT=/ci/out/step-summary.md
mkdir -p "$LOG" "$RES"
UNITY=${UNITY_BIN:-/opt/unity/Editor/Unity}
[ -x "$UNITY" ] || UNITY=$(command -v unity-editor)
: > "$REPORT"

say() { echo "$@" | tee -a "$REPORT"; }

say "### NIGHTFALL Unity tests"
say ""
say "unity binary: $(command -v "$UNITY" || echo 'NOT FOUND')"
"$UNITY" -version 2>&1 | head -3 | tee -a "$REPORT" || true
say ""
say "license env: UNITY_EMAIL set=${UNITY_EMAIL:+yes} UNITY_PASSWORD set=${UNITY_PASSWORD:+yes}"
say ""

say "#### license activation (Unity Licensing Client, personal)"
LC=$(find /opt/unity -name Unity.Licensing.Client -type f 2>/dev/null | head -1)
say "licensing client: ${LC:-NOT FOUND}"
if [ -n "${LC:-}" ]; then
  timeout 240 "$LC" --activate-all --include-personal \
    --username "$UNITY_EMAIL" --password "$UNITY_PASSWORD" > "$LOG/activate.log" 2>&1
  say "activation exit=$?"
  say '```'
  grep -aiE 'success|activat|entitlement|error' "$LOG/activate.log" | head -10 >> "$REPORT" || say "(no match)"
  say '```'
fi

say "#### create project"
"$UNITY" -batchmode -nographics -quit -createProject "$PROJ" -logFile "$LOG/create.log"
say "createProject exit=$?"
if [ -f "$LOG/create.log" ]; then
  say '```'
  tail -20 "$LOG/create.log" >> "$REPORT"
  say '```'
fi

say "#### packages: uGUI from the image, then the test framework"
BUILTIN=/opt/unity/Editor/Data/Resources/PackageManager/BuiltInPackages
if [ -d "$BUILTIN/com.unity.ugui" ]; then
  rm -rf "$PROJ/Packages/com.unity.ugui"
  cp -r "$BUILTIN/com.unity.ugui" "$PROJ/Packages/com.unity.ugui"
  rm -rf "$PROJ/Packages/com.unity.ugui/Tests" "$PROJ/Packages/com.unity.ugui/Tests.meta"
fi
python3 - "$PROJ/Packages/manifest.json" <<'PY' 2>&1 | tee -a "$REPORT"
import json, sys
p = sys.argv[1]
m = json.load(open(p))
deps = m.setdefault('dependencies', {})
deps['com.unity.ugui'] = 'file:com.unity.ugui'
deps['com.unity.test-framework'] = '1.4.6'
m['dependencies'] = dict(sorted(deps.items()))
json.dump(m, open(p, 'w'), indent=2)
print('ugui:', deps['com.unity.ugui'], '| test framework:', deps['com.unity.test-framework'])
PY

say "#### project settings: Active Input Handling = Both"
python3 - "$PROJ/ProjectSettings/ProjectSettings.asset" <<'PY' 2>&1 | tee -a "$REPORT"
import re, sys
p = sys.argv[1]
s = open(p, encoding='utf-8').read()
if 'activeInputHandler:' in s:
    s = re.sub(r'activeInputHandler: \d+', 'activeInputHandler: 2', s)
else:
    s = s.rstrip('\n') + '\n  activeInputHandler: 2\n'
open(p, 'w', encoding='utf-8').write(s)
print('activeInputHandler set to 2')
PY

say "#### the game's scripts"
mkdir -p "$PROJ/Assets"
for d in BattlefieldFPS NightfallAddons; do
  if [ -d "/ci/src/Assets/$d" ]; then cp -r "/ci/src/Assets/$d" "$PROJ/Assets/"; fi
done
# the build plumbing (Assets/CI) is editor-only and downloads models, so it is not part of a test run
say "scripts copied: $(find "$PROJ/Assets" -name '*.cs' | wc -l) .cs files"

say "#### test assembly"
mkdir -p "$PROJ/Assets/Tests/EditMode" "$PROJ/Assets/Tests/PlayMode"
cat > "$PROJ/Assets/Tests/EditMode/EditModeTests.asmdef" <<'ASMDEF'
{
    "name": "Nightfall.EditModeTests",
    "rootNamespace": "",
    "references": ["UnityEngine.TestRunner", "UnityEditor.TestRunner"],
    "includePlatforms": ["Editor"],
    "excludePlatforms": [],
    "allowUnsafeCode": false,
    "overrideReferences": true,
    "precompiledReferences": ["nunit.framework.dll"],
    "autoReferenced": false,
    "defineConstraints": ["UNITY_INCLUDE_TESTS"],
    "versionDefines": [],
    "noEngineReferences": false
}
ASMDEF
cat > "$PROJ/Assets/Tests/PlayMode/PlayModeTests.asmdef" <<'ASMDEF'
{
    "name": "Nightfall.PlayModeTests",
    "rootNamespace": "",
    "references": ["UnityEngine.TestRunner"],
    "includePlatforms": [],
    "excludePlatforms": [],
    "allowUnsafeCode": false,
    "overrideReferences": true,
    "precompiledReferences": ["nunit.framework.dll"],
    "autoReferenced": false,
    "defineConstraints": ["UNITY_INCLUDE_TESTS"],
    "versionDefines": [],
    "noEngineReferences": false
}
ASMDEF

cat > "$PROJ/Assets/Tests/EditMode/TuningGuards.cs" <<'TESTS'
using System.IO;
using NUnit.Framework;

namespace Nightfall.Tests
{
    /// <summary>
    /// Guards the numbers the gameplay passes were measured against. These read the source rather than
    /// the running game, so they catch a silent revert of a tuned value on the next run.
    /// </summary>
    public class TuningGuards
    {
        private static string Source(string relative)
        {
            string root = Directory.GetCurrentDirectory();
            string path = Path.Combine(root, "Assets", relative);
            Assert.IsTrue(File.Exists(path), "missing source file: " + path);
            return File.ReadAllText(path);
        }

        [Test]
        public void MovementSpeedsMatchTheMovementPass()
        {
            string s = Source("BattlefieldFPS/Scripts/Player/PlayerController.cs");
            StringAssert.Contains("TunedWalkSpeed = 4.2f", s);
            StringAssert.Contains("TunedSprintSpeed = 6.2f", s);
            StringAssert.Contains("TunedCrouchSpeed = 2.2f", s);
            StringAssert.Contains("TunedAcceleration = 25f", s);
        }

        [Test]
        public void StaminaDrainsWhileSprintingAndBlocksAnEmptyBar()
        {
            string s = Source("BattlefieldFPS/Scripts/Player/PlayerController.cs");
            StringAssert.Contains("staminaDrainPerSecond = 22f", s);
            StringAssert.Contains("staminaRecoverPerSecond = 14f", s);
            StringAssert.Contains("staminaSprintUnlock", s);
            StringAssert.Contains("NFSTAMINA empty", s);
        }

        [Test]
        public void WeaponBloomHoldsWhileFiring()
        {
            string s = Source("BattlefieldFPS/Scripts/Weapons/WeaponInstance.cs");
            StringAssert.Contains("BloomHoldSeconds", s);
            StringAssert.Contains("BloomRecoveryDegPerSecond", s);
            StringAssert.Contains("NFSHOTADD", s);
        }

        [Test]
        public void SoldierPosePutsTheRifleOnTheChest()
        {
            string s = Source("NightfallAddons/Characters/SoldierSkin.cs");
            StringAssert.Contains("ChestWeaponSocket", s);
            StringAssert.Contains("SetIKPositionWeight", s);
            StringAssert.Contains("spine2", s.ToLowerInvariant());
        }
    }
}
TESTS

cat > "$PROJ/Assets/Tests/PlayMode/PlayModeSmoke.cs" <<'TESTS'
using System.Collections;
using NUnit.Framework;
using UnityEngine;
using UnityEngine.TestTools;

namespace Nightfall.Tests
{
    /// <summary>
    /// A PlayMode test that actually runs frames in a player loop: it is the proof that the suite is
    /// executing inside the engine and not only compiling.
    /// </summary>
    public class PlayModeSmoke
    {
        [UnityTest]
        public IEnumerator EngineRunsFrames()
        {
            var go = new GameObject("nightfall-test-probe");
            var marker = go.AddComponent<Probe>();
            float start = Time.time;
            yield return null;
            yield return null;
            Assert.IsTrue(marker.Ticked >= 1, "the probe did not tick, the player loop is not running");
            Assert.Greater(Time.time, start, "time did not advance");
            Object.Destroy(go);
        }

        private class Probe : MonoBehaviour
        {
            public int Ticked;
            private void Update() { Ticked++; }
        }
    }
}
TESTS

run_suite() {
  local platform="$1" out="$2"
  say ""
  say "#### $platform"
  local start=$SECONDS
  "$UNITY" -batchmode -nographics -projectPath "$PROJ" \
    -runTests -testPlatform "$platform" \
    -testResults "$RES/$out.xml" -logFile "$LOG/$out.log"
  local code=$?
  say "$platform exit=$code seconds=$((SECONDS - start))"
  say ""
  say "license/compile lines:"
  say '```'
  grep -iE 'licens|error CS|No valid Unity Editor license|Aborting batchmode|Cannot perform' "$LOG/$out.log" 2>/dev/null | head -12 >> "$REPORT" || say "(none)"
  say '```'
  say ""
  say "log tail:"
  say '```'
  tail -25 "$LOG/$out.log" 2>/dev/null >> "$REPORT" || say "(no log)"
  say '```'
  return 0
}

run_suite EditMode editmode
run_suite PlayMode playmode

say ""
say "#### parsed results"
python3 - <<'PY' 2>&1 | tee -a "$REPORT"
import glob, json, xml.etree.ElementTree as ET
summary = {}
for f in sorted(glob.glob('/ci/out/results/*.xml')):
    name = f.rsplit('/', 1)[-1]
    try:
        r = ET.parse(f).getroot()
        summary[name] = {
            'total': r.get('total'), 'passed': r.get('passed'), 'failed': r.get('failed'),
            'skipped': r.get('skipped'), 'duration_s': r.get('duration'), 'result': r.get('result'),
            'testcases': [{'name': tc.get('fullname'), 'result': tc.get('result'),
                           'duration_s': tc.get('duration')} for tc in r.iter('test-case')],
        }
    except Exception as e:
        summary[name] = {'error': repr(e)}
if not summary:
    summary = {'error': 'no NUnit XML was produced'}
print(json.dumps(summary, indent=2))
open('/ci/out/results/summary.json', 'w').write(json.dumps(summary, indent=2))
PY

if ls "$RES"/*.xml >/dev/null 2>&1; then
  python3 - <<'PY'
import json, sys
s = json.load(open('/ci/out/results/summary.json'))
bad = [k for k, v in s.items() if v.get('failed') not in (None, '0')]
missing = [k for k, v in s.items() if v.get('total') in (None, '0')]
if bad or missing:
    print('failing suites:', bad, '| empty suites:', missing)
sys.exit(1 if (bad or missing) else 0)
PY
  exit $?
fi
echo "no test results were produced" | tee -a "$REPORT"
exit 1
