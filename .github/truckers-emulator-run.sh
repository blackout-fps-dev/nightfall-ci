#!/usr/bin/env bash
# Runs inside the booted emulator (reactivecircus/android-emulator-runner).
# Installs the truckers APK, opens it, and captures the evidence build 1 needs:
#   chase view, cockpit view, the dash gauges, a frame rate measurement.
set -uo pipefail
WAIT="${WAIT_SECONDS:-70}"
mkdir -p out

echo "--- emulator ---"
adb devices
adb shell wm size | tr -d '\r' | tee out/wm-size.txt

adb shell settings put secure immersive_mode_confirmations confirmed || true
adb shell settings put global hide_error_dialogs 1 || true
adb shell settings put global window_animation_scale 0 || true
adb shell settings put global transition_animation_scale 0 || true
adb shell settings put global animator_duration_scale 0 || true

echo "--- install ---"
adb install -r -g app.apk > out/install.txt 2>&1 || { cat out/install.txt; echo "install failed" > out/verdict.txt; exit 1; }
cat out/install.txt

pkg=$(aapt2=$(ls "${ANDROID_SDK_ROOT:-$ANDROID_HOME}"/build-tools/*/aapt2 2>/dev/null | head -1); "$aapt2" dump badging app.apk 2>/dev/null | sed -n "1s/.*package: name='\([^']*\)'.*/\1/p")
echo "package: $pkg"
act=$(adb shell cmd package resolve-activity --brief "$pkg" | tr -d '\r' | tail -1)
echo "activity: $act"

adb logcat -c || true
adb shell am start -W -n "$act" > out/am-start.txt 2>&1 || true
cat out/am-start.txt

# a cold software-rendered emulator sometimes kills the app on its first launch: make sure
# it is really up before driving, and relaunch if it is not
for attempt in 1 2 3; do
  sleep 8
  if adb shell pidof "$pkg" 2>/dev/null | tr -d '\r' | grep -q .; then echo "app up on attempt $attempt"; break; fi
  echo "app not running after launch attempt $attempt, relaunching"
  adb shell input keyevent KEYCODE_HOME || true
  adb logcat -c || true
  adb shell am start -W -n "$act" >> out/am-start.txt 2>&1 || true
done

shot() { adb exec-out screencap -p > "out/$1"; echo "shot $1"; }

adb exec-out screencap -p > out/00-launch.png
read -r FW FH <<EOF
$(python3 -c "
import struct
d=open('out/00-launch.png','rb').read(33)
print(struct.unpack('>I',d[16:20])[0], struct.unpack('>I',d[20:24])[0])
" 2>/dev/null || echo "0 0")
EOF
echo "framebuffer: ${FW}x${FH}" | tee out/framebuffer.txt
W=${FW:-1920}; H=${FH:-1080}
tap() { adb shell input tap "$(awk -v a=$W -v f=$1 'BEGIN{printf "%d",a*f}')" "$(awk -v a=$H -v f=$2 'BEGIN{printf "%d",a*f}')" || true; }

echo "--- let the scene load (${WAIT}s) ---"
sleep "$WAIT"
shot 01-chase.png

echo "--- frame rate, chase view ---"
f1=$(adb shell dumpsys gfxinfo "$pkg" 2>/dev/null | tr -d '\r' | grep -m1 -i 'Total frames rendered' | grep -oE '[0-9]+')
sleep 10
f2=$(adb shell dumpsys gfxinfo "$pkg" 2>/dev/null | tr -d '\r' | grep -m1 -i 'Total frames rendered' | grep -oE '[0-9]+')
echo "frames ${f1:-0} -> ${f2:-0}" | tee out/fps-chase.txt
awk -v a="${f1:-0}" -v b="${f2:-0}" 'BEGIN{ if (b>a) printf "chase fps %.1f\n", (b-a)/10.0; else print "chase fps unknown" }' | tee -a out/fps-chase.txt

echo "--- start the engine ---"
# the HUD canvas scales with the screen (ScaleWithScreenSize, match 0.5): on a 2340x1080
# framebuffer the canvas is 1413x652 units at 1.656, so ENGINE's centre sits at
# 0.9406 of the width and 0.1074 of the height from the top
tap 0.9406 0.1074
sleep 3
shot 02-engine.png

echo "--- switch to the cab (CAM button, top right, beside ENGINE) ---"
tap 0.8415 0.1074
sleep 4
shot 03-cockpit.png

echo "--- frame rate, cockpit view ---"
g1=$(adb shell dumpsys gfxinfo "$pkg" 2>/dev/null | tr -d '\r' | grep -m1 -i 'Total frames rendered' | grep -oE '[0-9]+')
sleep 10
g2=$(adb shell dumpsys gfxinfo "$pkg" 2>/dev/null | tr -d '\r' | grep -m1 -i 'Total frames rendered' | grep -oE '[0-9]+')
awk -v a="${g1:-0}" -v b="${g2:-0}" 'BEGIN{ if (b>a) printf "cockpit fps %.1f\n", (b-a)/10.0; else print "cockpit fps unknown" }' | tee out/fps-cockpit.txt

echo "--- shift into first on the gear pad, then drive ---"
# the gear pad moved to the left side: anchor (0,0), pivot centre, anchoredPosition (190,320),
# 208x208, gates at +-0.55 of the half-size (68 units). On a 2340x1080 framebuffer the canvas is
# 1413x652 units, so the 1 gate (local -13.6, +37.4) sits at 176.4/1413 = 0.1248 across and
# 357.4/652 = 0.5482 up from the bottom, i.e. 0.4518 down from the top. A tap on a gate shifts.
gear_of() {
  adb logcat -d -v time 2>/dev/null | grep -a "TRUCKERS: drive speed" | tail -1 | grep -oE "gear -?[0-9]+" | tail -1
}
probe() {
  echo "probe $1,$2" | tee -a out/gear-probe.txt
  tap "$1" "$2"
  sleep 3
  adb logcat -d -v time 2>/dev/null | grep -a "TRUCKERS: gear pad" | tail -1 | tee -a out/gear-probe.txt
  g=$(gear_of); echo "  now $g" | tee -a out/gear-probe.txt
  case "$g" in "gear 1"*) return 0;; *) return 1;; esac
}
got=1
probe 0.1248 0.4518 || probe 0.1248 0.40 || probe 0.1248 0.50 || probe 0.10 0.4518 || \
  probe 0.17 0.4518 || probe 0.1248 0.56 || got=0
if [ "$got" = "0" ]; then echo "no gate tap landed in first" | tee -a out/gear-probe.txt; fi

GX=$(awk -v a=$W 'BEGIN{printf "%d",a*0.927}')
GY=$(awk -v a=$H 'BEGIN{printf "%d",a*0.873}')
echo "holding GAS at $GX,$GY for 20s"
adb shell input swipe "$GX" "$GY" "$GX" "$GY" 20000 &
HOLDPID=$!
for i in 1 2 3 4 5 6 7 8 9; do
  sleep 2
  adb logcat -d -v time 2>/dev/null | grep -a "TRUCKERS: drive\|TRUCKERS: fps" | tail -2 | tee -a out/drive-samples.txt
done
wait $HOLDPID || true
sleep 2
shot 04-driving-cab.png

echo "--- back to the outside while moving ---"
tap 0.8415 0.1074
sleep 5
shot 05-driving-outside.png

adb shell screenrecord --time-limit 10 --bit-rate 4000000 /sdcard/drive.mp4 &
RECPID=$!
sleep 11
wait $RECPID || true
adb pull /sdcard/drive.mp4 out/drive.mp4 2>/dev/null && ls -l out/drive.mp4 || echo "no video"

echo "--- evidence ---"
adb shell ps -A > out/ps.txt 2>&1 || true
adb logcat -d -v time > out/logcat-full.txt 2>&1 || true
grep -aE 'AndroidRuntime|FATAL|SIGSEGV|TRUCKERS:|Unity   ' out/logcat-full.txt > out/logcat-interesting.txt || true

pid=$(adb shell pidof "$pkg" | tr -d '\r' | awk '{print $1}')
alive=no; [ -n "$pid" ] && alive=yes
fatal=no
grep -aqE 'FATAL EXCEPTION|AndroidRuntime: FATAL|SIGSEGV' out/logcat-full.txt && fatal=yes
{
  echo "apk: ${APK_URL:-unknown}"
  echo "package: $pkg"
  echo "process alive at the end: $alive (pid=${pid:-none})"
  echo "fatal in logcat: $fatal"
  echo "truckers log lines:"
  grep -a 'TRUCKERS:' out/logcat-full.txt | tail -15 | sed 's/^/  /' || true
} | tee out/verdict.txt

if [ "$alive" != "yes" ]; then echo "APP PROCESS IS NOT ALIVE"; exit 1; fi
if [ "$fatal" = "yes" ]; then echo "FATAL EXCEPTION"; exit 1; fi
echo "APP STAYED UP"
