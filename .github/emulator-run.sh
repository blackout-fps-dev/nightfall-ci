#!/usr/bin/env bash
# Runs inside the Android emulator that reactivecircus/android-emulator-runner has already booted.
# Kept as a real file because that action executes every line of its inline `script:` separately
# with sh -c, which breaks multi-line bash.
#
# Env: WAIT_SECONDS (default 90)
# Produces, under out/:
#   01-launch.png          the first frame after the app starts
#   02-hud.png             the HUD after the scene settled
#   03-weapon-1.png .. 06-weapon-4.png   one shot per weapon button (1..4)
#   07-move.png            after a joystick drag (moving)
#   08-fire.png            while firing
#   09-after-30s.png       thirty seconds into the match
#   gameplay.mp4           ~12 s screen recording of moving + firing
#   logcat-*.txt, verdict.txt
set -uo pipefail

WAIT="${WAIT_SECONDS:-90}"
mkdir -p out

echo "--- emulator ---"
adb devices
echo "sdk: $(adb shell getprop ro.build.version.sdk | tr -d '\r')"
adb shell wm size | tr -d '\r' | tee out/wm-size.txt

echo "--- silence system overlays ---"
adb shell settings put secure immersive_mode_confirmations confirmed || true
adb shell settings put global hide_error_dialogs 1 || true
adb shell settings put global window_animation_scale 0 || true
adb shell settings put global transition_animation_scale 0 || true
adb shell settings put global animator_duration_scale 0 || true

# a headless emulator can boot with the screen off and the keyguard up; the launched activity is
# then paused one second after it starts, which is exactly the APP_CMD_PAUSE seen in the logs.
echo "--- wake the device and keep it awake ---"
adb shell input keyevent KEYCODE_WAKEUP || true
adb shell wm dismiss-keyguard || true
adb shell settings put system screen_off_timeout 2147483647 || true
adb shell svc power stayon true || true
adb shell am broadcast -a android.intent.action.USER_PRESENT > /dev/null 2>&1 || true
echo "screen state: $(adb shell dumpsys power | grep -m1 -i 'mWakefulness=' | tr -d '\r')"

echo "--- install ---"
adb shell pm list packages -3 | tr -d '\r' | sort > /tmp/before.txt
if ! adb install -r -g app.apk > out/install.txt 2>&1; then
  echo "INSTALL FAILED"
  cat out/install.txt
  echo "install failed" > out/verdict.txt
  exit 1
fi
cat out/install.txt
adb shell pm list packages -3 | tr -d '\r' | sort > /tmp/after.txt

pkg=$(comm -13 /tmp/before.txt /tmp/after.txt | sed 's/^package://' | head -1)
if [ -z "$pkg" ]; then
  aapt2=$(ls "${ANDROID_SDK_ROOT:-$ANDROID_HOME}"/build-tools/*/aapt2 2>/dev/null | head -1)
  if [ -n "$aapt2" ]; then
    pkg=$("$aapt2" dump badging app.apk 2>/dev/null | sed -n "1s/.*package: name='\([^']*\)'.*/\1/p")
  fi
fi
if [ -z "$pkg" ]; then
  echo "COULD NOT DETERMINE THE PACKAGE NAME"
  echo "package unknown" > out/verdict.txt
  exit 1
fi
echo "package: $pkg"

act=$(adb shell cmd package resolve-activity --brief "$pkg" | tr -d '\r' | tail -1)
case "$act" in
  */*) ;;
  *) act=$(adb shell cmd package resolve-activity --brief -c android.intent.category.LAUNCHER "$pkg" | tr -d '\r' | tail -1) ;;
esac
echo "activity: $act"

echo "--- launch ---"
adb logcat -c || true
# the launcher is still finishing its own cold start right after boot and can take the foreground
# back a moment after the game launches; the game then gets APP_CMD_PAUSE before it ever gets a
# window and quits (pid gone, clean exit 0, no frames). Settle first, then verify the game really
# holds the foreground and relaunch once if it does not.
sleep 3
: > out/am-start.txt
launch_once() {
  adb shell am start -W -n "$act" >> out/am-start.txt 2>&1 || true
  sleep 4
  local focus pid
  focus=$(adb shell dumpsys window 2>/dev/null | grep -m1 mCurrentFocus | tr -d '\r') || true
  pid=$(adb shell pidof "$pkg" | tr -d '\r') || true
  echo "focus: ${focus:-unknown}"
  echo "pid: ${pid:-none}"
  case "$focus" in
    *"$pkg"*) if [ -n "$pid" ]; then return 0; fi ;;
  esac
  return 1
}
if ! launch_once; then
  echo "--- launch did not hold the foreground, retrying once ---"
  adb shell am force-stop "$pkg" || true
  sleep 2
  launch_once || echo "launch retry also did not hold the foreground"
fi
cat out/am-start.txt

# the game runs in landscape, so the framebuffer size is not wm size; take it from a shot
adb exec-out screencap -p > out/01-launch.png
read -r FW FH <<EOF
$(python3 -c "
import struct
d=open('out/01-launch.png','rb').read(33)
print(struct.unpack('>I',d[16:20])[0], struct.unpack('>I',d[20:24])[0])
" 2>/dev/null || echo "0 0")
EOF
echo "framebuffer: ${FW}x${FH}" | tee out/framebuffer.txt

W=${FW:-1280}; H=${FH:-720}
if [ "$W" -lt "$H" ]; then
  size=$(adb shell wm size | tr -d '\r' | grep -oE '[0-9]+x[0-9]+' | tail -1)
  W=${size%x*}; H=${size#*x}
fi
tap() { adb shell input tap "$(awk -v a=$W -v f=$1 'BEGIN{printf "%d",a*f}')" "$(awk -v a=$H -v f=$2 'BEGIN{printf "%d",a*f}')" || true; }
shot() { adb exec-out screencap -p > "out/$1"; echo "shot $1"; }

echo "--- let the scene load (${WAIT}s) ---"
sleep "$WAIT"
shot 02-hud.png

# photo mode pins the nearest soldier in front of the camera so the rifle carry can be judged; it runs
# straight after the scene settles, while the round is still live and no end-of-match panel covers him
echo "--- photo mode: pin a soldier in front of the camera ---"
tap 0.216 0.385
sleep 3
shot 15-photo-bot.png
sleep 2
shot 15b-photo-bot.png
tap 0.216 0.385

echo "--- reload: the frames that matter ---"
# spend a few rounds first, otherwise RLD has nothing to do
tap 0.86 0.78; sleep 1
tap 0.86 0.78; sleep 1
tap 0.86 0.78; sleep 1
shot 10-reload-a.png
# RLD, then four moments through the reload (about 0.4 s apart)
adb shell input tap "$(awk -v a=$W 'BEGIN{printf "%d",a*0.814}')" "$(awk -v a=$H 'BEGIN{printf "%d",a*0.784}')" || true
sleep 1
shot 11-reload-b.png
sleep 1
shot 12-reload-c.png
sleep 1
shot 13-reload-d.png
sleep 2
shot 14-reload-e.png

echo "--- the four weapon buttons along the bottom centre ---"
i=1
for fx in 0.40 0.455 0.51 0.565; do
  tap "$fx" 0.955
  sleep 6
  shot "0$((i+2))-weapon-$i.png"
  i=$((i+1))
done

echo "--- back to the rifle (M416) so the clip is the rifle, not the shotgun ---"
tap 0.40 0.955
sleep 3
shot 09-rifle.png

echo "--- aim down sight, same session ---"
tap 0.816 0.637
sleep 2
shot 10-ads.png
tap 0.816 0.637
sleep 1

echo "--- move: drag the joystick on the left ---"
adb shell input swipe "$(awk -v a=$W 'BEGIN{printf "%d",a*0.11}')" "$(awk -v a=$H 'BEGIN{printf "%d",a*0.82}')" \
                     "$(awk -v a=$W 'BEGIN{printf "%d",a*0.11}')" "$(awk -v a=$H 'BEGIN{printf "%d",a*0.62}')" 1200 || true
sleep 4
shot 07-move.png

# the stamina bar only empties after ~4.5 s of sprinting, so hold the stick pushed up long enough for
# the drain, the empty state and the sprint block to show up in the log and in a frame
echo "--- hold the stick up for 8 s: sprint until the stamina bar empties ---"
adb shell input swipe "$(awk -v a=$W 'BEGIN{printf "%d",a*0.11}')" "$(awk -v a=$H 'BEGIN{printf "%d",a*0.82}')" \
                     "$(awk -v a=$W 'BEGIN{printf "%d",a*0.11}')" "$(awk -v a=$H 'BEGIN{printf "%d",a*0.38}')" 8000 || true
sleep 1
shot 07b-sprint-drained.png

echo "--- if the round has ended, tap PLAY AGAIN so the clip is live play ---"
tap 0.50 0.592
sleep 2
shot 09b-live.png

echo "--- record ~12 s of moving and firing ---"
adb shell screenrecord --time-limit 12 --bit-rate 4000000 /sdcard/gameplay.mp4 &
RECPID=$!
sleep 2
tap 0.11 0.62            # push the joystick forward again (running)
sleep 1
for n in 1 2 3 4 5 6; do tap 0.86 0.78; sleep 1; done   # fire button
sleep 1
adb shell input swipe "$(awk -v a=$W 'BEGIN{printf "%d",a*0.7}')" "$(awk -v a=$H 'BEGIN{printf "%d",a*0.5}')" \
                     "$(awk -v a=$W 'BEGIN{printf "%d",a*0.4}')" "$(awk -v a=$H 'BEGIN{printf "%d",a*0.5}')" 600 || true
wait $RECPID || true
sleep 2
adb pull /sdcard/gameplay.mp4 out/gameplay.mp4 2>/dev/null && ls -l out/gameplay.mp4 || echo "no video pulled"
shot 08-fire.png

echo "--- hold FIRE for 2 s so the burst bloom can be measured ---"
# a tap fires one shot and the bloom decays before the next one, so hold the button instead
adb shell input swipe "$(awk -v a=$W 'BEGIN{printf "%d",a*0.86}')" "$(awk -v a=$H 'BEGIN{printf "%d",a*0.78}')" \
                     "$(awk -v a=$W 'BEGIN{printf "%d",a*0.86}')" "$(awk -v a=$H 'BEGIN{printf "%d",a*0.78}')" 2000 || true
sleep 1
shot 08b-burst.png
grep -a 'SHOT' /dev/null 2>/dev/null || true

sleep 20
shot 09-after-30s.png

echo "--- evidence ---"
adb shell dumpsys activity activities > out/activity.txt 2>&1 || true
adb shell ps -A > out/ps.txt 2>&1 || true
adb logcat -d -v time > out/logcat-full.txt 2>&1 || true
adb logcat -b crash -d -v time > out/logcat-crash.txt 2>&1 || true
grep -aE 'AndroidRuntime|FATAL|SIGSEGV|signal 11|Unity|libc  |ANR in|Force finishing' \
  out/logcat-full.txt > out/logcat-interesting.txt || true

echo "--- verdict ---"
pid=$(adb shell pidof "$pkg" | tr -d '\r' | awk '{print $1}')
alive=no; [ -n "$pid" ] && alive=yes
fatal=no
if grep -aqE 'FATAL EXCEPTION|AndroidRuntime: FATAL|FATAL: main|SIGSEGV' out/logcat-full.txt; then fatal=yes; fi
frames=$(adb shell dumpsys gfxinfo "$pkg" 2>/dev/null | tr -d '\r' | grep -m1 -i 'Total frames rendered' || true)
{
  echo "apk: ${APK_URL:-unknown}"
  echo "package: $pkg"
  echo "activity: $act"
  echo "process alive at the end: $alive (pid=${pid:-none})"
  echo "fatal in logcat: $fatal"
  echo "frames: ${frames:-unknown}"
  echo "last unity lines:"
  grep -a 'Unity' out/logcat-full.txt | tail -8 | sed 's/^/  /' || true
} | tee out/verdict.txt

if [ "$alive" != "yes" ]; then echo "APP PROCESS IS NOT ALIVE"; exit 1; fi
if [ "$fatal" = "yes" ]; then echo "FATAL EXCEPTION IN LOGCAT"; grep -aE -A 25 'FATAL EXCEPTION' out/logcat-full.txt | head -60; exit 1; fi
echo "APP STAYED UP WITH NO FATAL EXCEPTION"
