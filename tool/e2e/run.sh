#!/usr/bin/env bash
# End-to-end flows on the Android emulator against the local e2e server
# (DAS-109). One command; prints PASS/FAIL per flow; a screenshot per step
# lands under build/e2e/<timestamp>/<flow>/ (gitignored, never committed).
#
#   tool/e2e/run.sh                 # every flow, in order
#   tool/e2e/run.sh flow_03_sell    # one flow (the server is reset first all the same)
#
# Knobs (environment):
#   E2E_PORT        the local server's port (8000); the app is pointed at http://10.0.2.2:$E2E_PORT
#   E2E_WINDOW=1    show the emulator's window. Headless by default: with a window the
#                   emulator crashed itself twice mid-run on this Mac (QEMU "hanging thread")
#   E2E_KEEP_EMULATOR=1  leave the emulator running afterwards (it is stopped by default, with
#                   Gradle's and Kotlin's daemons: a 16 GB Mac also runs agents, VS Code and a backend)
#   E2E_BILL_IMAGE  the photo the virtual camera shows. Default: a real bill from the local
#                   copies of the shops' uploads (../local-db/app-storage, else the backend's
#                   tests/storage), falling back to the server's generated .e2e/sample_bill.jpg.
#                   Those copies stay outside the repos; never commit one.
#   E2E_CAMERA      imagefile (default: the image fills the camera frame) or virtualscene
#                   (the image is a poster on the wall of the emulator's 3D room)
#   E2E_AVD         the virtual device (dastavez_e2e)
#   E2E_KEEP_SERVER=1  do not stop the server afterwards
#   E2E_NO_SERVER=1    the server is already up and reset (for repeated runs while developing a flow)
#   E2E_FLOW_MINUTES   a flow still running after this long (20) is stopped and FAILs, so a hung
#                   Patrol or Gradle cannot hold the heavy-test lock for hours (it once sat 85
#                   minutes with an empty log before its build started, DAS-153)
#   E2E_FAKE_OUTCOME   how the fake extractor reads every photo (clean). A flow that needs a
#                   flagged bill names its own in flow_outcome() below; before it the server is
#                   started again with that outcome (a fresh seed), and again after for the rest
#
# One heavy test at a time on this machine: a run takes $HEAVY_LOCK (a directory, shared with
# any other worktree or agent that honours it) and refuses to start while another holds it.
#
# Needs: the Android SDK and JDK that `flutter doctor` reports, patrol_cli on
# PATH (`flutter pub global activate patrol_cli`), the local Postgres and
# Redis the backend's ops/e2e_server.sh needs, and ../bahi_backend checked out
# beside this repo. The AVD is created once by tool/e2e/create_avd.sh.
set -uo pipefail

APP_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
BACKEND_DIR="${E2E_BACKEND_DIR:-$APP_DIR/../bahi_backend}"
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
export JAVA_HOME="${JAVA_HOME:-/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home}"
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$HOME/.pub-cache/bin:$PATH"
AVD="${E2E_AVD:-dastavez_e2e}"
PORT="${E2E_PORT:-8000}"
export E2E_CUSTOMERS="${E2E_CUSTOMERS:-1}"   # the server seeds the second shop and 62 customers (DAS-216)
SERIAL="emulator-5554"
PACKAGE="com.dastavez.app"
RUN_DIR="$APP_DIR/build/e2e/$(date +%Y%m%d-%H%M%S)"
ALL_FLOWS=(flow_01_signup flow_02_photograph flow_03_sell flow_04_export flow_05_logout_login flow_06_folder_upload flow_07_corrections flow_08_sell_loose flow_09_sell_unstocked flow_10_schedule flow_11_blank_subtotal flow_12_home flow_13_stale_removed flow_14_already_saved flow_15_purchases_search flow_16_edit_sale flow_17_customers flow_18_customer_rx flow_19_customers_other_shop flow_20_customer_code flow_21_day_page flow_23_sales_search flow_24_multi_bills flow_25_referral flow_26_add_medicine flow_27_verify_email)
FLOWS=("$@"); [ $# -eq 0 ] && FLOWS=("${ALL_FLOWS[@]}")

say() { printf '\n== %s\n' "$*"; }
die() { printf 'e2e: %s\n' "$*" >&2; exit 2; }

# --- 0. one heavy test at a time, and nothing left running afterwards ----------
HEAVY_LOCK="${E2E_HEAVY_LOCK:-/tmp/dastavez-heavy-test.lock}"
WAIT_MAX="${E2E_WAIT_MINUTES:-90}"
MIN_FREE="${E2E_MIN_FREE_PCT:-35}"   # memory_pressure's "free percentage" before the emulator boots
free_pct() { memory_pressure 2>/dev/null | awk -F': ' '/free percentage/{gsub(/%/,"",$2); print $2+0}'; }
waited=0
# Another engineer's heavy test (an emulator, a simulator, Chromium, a load test) holds the
# lock: wait for it rather than run two at once. Then wait for memory, which agents, VS Code
# and builds also use.
until mkdir "$HEAVY_LOCK" 2>/dev/null; do
  [ "$waited" -ge "$WAIT_MAX" ] && die "still busy after $WAIT_MAX min: $(cat "$HEAVY_LOCK/owner" 2>/dev/null || echo unknown) (remove $HEAVY_LOCK if that run is gone)"
  [ "$waited" -eq 0 ] && say "waiting for another heavy test: $(cat "$HEAVY_LOCK/owner" 2>/dev/null || echo unknown)"
  sleep 60; waited=$((waited + 1))
done
echo "e2e run.sh in $(pwd) since $(date '+%H:%M') (pid $$)" >"$HEAVY_LOCK/owner"
cleanup() {
  [ -n "${MAILBOX_PID:-}" ] && kill "$MAILBOX_PID" 2>/dev/null
  if [ "${E2E_KEEP_EMULATOR:-}" != 1 ]; then
    adb -s "$SERIAL" emu kill >/dev/null 2>&1
    (cd "$APP_DIR/android" && ./gradlew --stop >/dev/null 2>&1)
    pkill -f KotlinCompileDaemon >/dev/null 2>&1
  fi
  # Here rather than at the end, so a run that is stopped stops its server too.
  if [ "${E2E_NO_SERVER:-}" != 1 ] && [ "${E2E_KEEP_SERVER:-}" != 1 ]; then
    (cd "$BACKEND_DIR" && E2E_PORT="$PORT" ops/e2e_server.sh down >/dev/null 2>&1)
  fi
  rm -rf "$HEAVY_LOCK"
}
trap cleanup EXIT
while [ "$(free_pct)" -lt "$MIN_FREE" ] 2>/dev/null; do
  [ "$waited" -ge "$WAIT_MAX" ] && die "memory still under $MIN_FREE% free after $WAIT_MAX min"
  say "waiting for memory: $(free_pct)% free, want $MIN_FREE%"
  sleep 60; waited=$((waited + 1))
done

for tool in adb emulator patrol flutter python3; do
  command -v "$tool" >/dev/null || die "$tool not on PATH (see the header of this script)"
done
[ -d "$BACKEND_DIR" ] || die "backend not found at $BACKEND_DIR (set E2E_BACKEND_DIR)"

# --- 1. the server: fresh seed every run -------------------------------------
if [ "${E2E_NO_SERVER:-}" != 1 ]; then
  say "server: ops/e2e_server.sh up (port $PORT), reading every photo as '${E2E_FAKE_OUTCOME-clean}'"
  # Always a fresh start, never a `reset` of a server already up: a reset keeps
  # the outcome that server was started with, and a server another session left
  # on `totals` made the photo flows fail (2026-11-14).
  (cd "$BACKEND_DIR" && E2E_PORT="$PORT" ops/e2e_server.sh down >/dev/null 2>&1)
  (cd "$BACKEND_DIR" && E2E_PORT="$PORT" E2E_FAKE_OUTCOME="${E2E_FAKE_OUTCOME-clean}" FAKE_EXTRACTOR_REPEAT_NUMBER=false ops/e2e_server.sh up) \
    || die "server did not start"
fi
E2E_DIR="$BACKEND_DIR/.e2e"; [ "$PORT" != 8000 ] && E2E_DIR="$BACKEND_DIR/.e2e-$PORT"  # the server keeps its state per port
SEED="$E2E_DIR/seed.json"
[ -f "$SEED" ] || die "no seed at $SEED"
seed() { python3 -c "import json,sys; d=json.load(open(sys.argv[1]))
for k in sys.argv[2].split('.'): d=d[int(k)] if k.isdigit() else d[k]
print(d)" "$SEED" "$1"; }
# A REAL bill photo by default (user decision 2026-10-22), from the local copies
# of the shops' uploads, which live outside every repo and are never committed;
# the server's generated stand-in only when no copy is on this Mac.
BILL="${E2E_BILL_IMAGE:-}"
if [ -z "$BILL" ]; then
  for candidate in "$APP_DIR/../local-db/app-storage/9/3746f8e654a84a1c80b01b738f7a6f91.jpg" \
                   "$BACKEND_DIR/tests/storage/35/1168505745b34629b56d70ba21bb10d3.jpg" \
                   "$(seed sample_bill_image)"; do
    [ -f "$candidate" ] && { BILL="$candidate"; break; }
  done
fi
[ -f "$BILL" ] || die "bill image not found: $BILL"
CAMERA="${E2E_CAMERA:-imagefile}"
# DAS-233: the fake mailer's codes, served to the emulator (see tool/e2e/mailbox.py).
MAIL_PORT=$((PORT + 1000))
python3 "$APP_DIR/tool/e2e/mailbox.py" "$E2E_DIR/api.log" "$MAIL_PORT" >/dev/null 2>&1 &
MAILBOX_PID=$!

# --- 2. the emulator ---------------------------------------------------------
booted() { [ "$(adb -s $SERIAL shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ]; }
# The camera image is fixed at boot, so a running emulator that shows another
# image (or mode) is restarted rather than reused.
BOOTED_WITH="$APP_DIR/build/e2e/.booted_with"
WANT="$CAMERA $BILL"
if booted && [ "$(cat "$BOOTED_WITH" 2>/dev/null)" != "$WANT" ]; then
  say "emulator: running with another camera image; restarting"
  adb -s $SERIAL emu kill >/dev/null 2>&1
  for _ in $(seq 1 20); do booted || break; sleep 1; done
fi
if ! booted; then
  say "emulator: booting $AVD with camera $CAMERA $(basename "$BILL")"
  case "$CAMERA" in
    imagefile)    CAM=(-camera-back "imagefile:$BILL") ;;
    virtualscene) CAM=(-camera-back virtualscene -virtualscene-poster "wall=$BILL") ;;
    *) die "E2E_CAMERA must be imagefile or virtualscene" ;;
  esac
  WIN=(-no-window -no-audio); [ "${E2E_WINDOW:-}" = 1 ] && WIN=()
  mkdir -p "$RUN_DIR"
  # ${WIN[@]+"${WIN[@]}"}: an empty array is "unbound" to bash 3.2 under set -u.
  nohup emulator -avd "$AVD" -port 5554 -no-boot-anim -no-snapshot "${CAM[@]}" ${WIN[@]+"${WIN[@]}"} \
    >"$RUN_DIR/emulator.log" 2>&1 &
  for _ in $(seq 1 60); do booted && break; sleep 3; done
  booted || die "emulator did not boot in 3 minutes (see $RUN_DIR/emulator.log)"
  echo "$WANT" >"$BOOTED_WITH"
  # Animations off: a settle that waits on them is time wasted, and a
  # mid-animation tap is the classic flake.
  for s in window_animation_scale transition_animation_scale animator_duration_scale; do
    adb -s $SERIAL shell settings put global $s 0
  done
else
  say "emulator: already running ($SERIAL) with $(basename "$BILL")"
fi

# Wifi and data on: a flow that turns them off (flow 17's offline step) and fails
# leaves them off in the emulator's saved state, and every later flow then cannot log in.
adb -s $SERIAL shell svc wifi enable >/dev/null 2>&1; adb -s $SERIAL shell svc data enable >/dev/null 2>&1
# E2E_FONT_SCALE=1.5 runs every flow at large system text (the emulator is killed afterwards, so it does not stick).
[ -n "${E2E_FONT_SCALE:-}" ] && adb -s $SERIAL shell settings put system font_scale "$E2E_FONT_SCALE" >/dev/null 2>&1

# A fresh install once per run; Patrol wipes the app's data before each flow.
adb -s $SERIAL uninstall "$PACKAGE" >/dev/null 2>&1 || true

# --- 3. the flows ------------------------------------------------------------
DEFINES=(
  --dart-define "E2E_BASE_URL=http://10.0.2.2:$PORT"
  --dart-define "E2E_MAIL_URL=http://10.0.2.2:$MAIL_PORT"
  --dart-define "E2E_EMAIL=$(seed login.email)"
  --dart-define "E2E_PASSWORD=$(seed login.password)"
  --dart-define "E2E_PRODUCT=$(seed products.0.name)"
  --dart-define "E2E_VENDOR=$(seed supplier.name)"
  --dart-define "SALE_EDIT=true"
  --dart-define "RENAME_LINE=true"   # DAS-223
  --dart-define "DAY_PROFIT=true"   # DAS-222 profit tile and list
  --dart-define "CUSTOMERS=true"   # DAS-216; the seed below adds a second shop and 62 customers
  --dart-define "E2E_OTHER_EMAIL=$(seed other_shop.login.email)"
  --dart-define "E2E_OTHER_PASSWORD=$(seed other_shop.login.password)"
)
mkdir -p "$RUN_DIR"
RESULTS="$RUN_DIR/results.txt"; : >"$RESULTS"   # "<flow> <verdict>" per line (bash 3.2: no maps)
result() { grep "^$1 " "$RESULTS" | cut -d' ' -f2-; }
# The fake extractor reads every photo the same way for a whole server run.
flow_outcome() {
  case "$1" in
    flow_07_corrections) echo totals ;;   # a misread grand total: Needs review (DAS-153)
    flow_13_stale_removed) echo totals ;;   # a flagged bill to open, then discarded elsewhere (DAS-193)
    flow_11_blank_subtotal) echo blank_subtotal ;;   # no subtotal, a misread grand total (DAS-185)
    *) echo "${E2E_FAKE_OUTCOME-clean}" ;;
  esac
}
# Flow 14 needs every read to carry the same bill number (a copy of a saved bill); every
# other flow must not (a repeated number makes the next flow's bill a duplicate). The
# server is restarted for it, like for an outcome.
flow_repeat() { [ "$1" = flow_14_already_saved ] && echo true || echo false; }
outcome="${E2E_FAKE_OUTCOME-clean}"
repeat=false
cd "$APP_DIR"
for flow in "${FLOWS[@]}"; do
  target="integration_test/${flow}_test.dart"
  [ -f "$target" ] || { echo "$flow MISSING ($target)" >>"$RESULTS"; continue; }
  want="$(flow_outcome "$flow")"
  want_repeat="$(flow_repeat "$flow")"
  if { [ "$want" != "$outcome" ] || [ "$want_repeat" != "$repeat" ]; } && [ "${E2E_NO_SERVER:-}" != 1 ]; then
    say "server: again, reading every photo as '$want' (same bill number: $want_repeat)"
    (cd "$BACKEND_DIR" && E2E_PORT="$PORT" E2E_FAKE_OUTCOME="$want" FAKE_EXTRACTOR_REPEAT_NUMBER="$want_repeat" ops/e2e_server.sh up >/dev/null) \
      || { echo "$flow FAIL (server did not restart)" >>"$RESULTS"; continue; }
    outcome="$want"
    repeat="$want_repeat"
  fi
  say "flow $flow"
  rm -rf integration_test/screenshots
  # Patrol exits 0 when it found no test to run (an empty test APK), so the
  # summary line is checked too.
  patrol test -d "$SERIAL" -t "$target" "${DEFINES[@]}" <"/dev/null" >"$RUN_DIR/$flow.log" 2>&1 &
  patrol_pid=$!
  # The watchdog: stops this flow's Patrol (and the Dart and Gradle it runs)
  # if it outlives its time.
  # Stopping the watchdog must stop its sleep too: a sleep left behind holds
  # this script's output open, so a piped run never ends.
  ( trap 'kill "$nap" 2>/dev/null; exit' TERM
    sleep $(( ${E2E_FLOW_MINUTES:-20} * 60 )) & nap=$!
    wait "$nap"
    touch "$RUN_DIR/$flow.timedout"
    pkill -TERM -f "patrol test -d $SERIAL" 2>/dev/null; pkill -TERM -P "$patrol_pid" 2>/dev/null
    kill -TERM "$patrol_pid" 2>/dev/null ) &
  watchdog=$!
  wait "$patrol_pid"; patrol_rc=$?
  kill "$watchdog" 2>/dev/null; wait "$watchdog" 2>/dev/null
  if [ -f "$RUN_DIR/$flow.timedout" ]; then
    echo "$flow FAIL (stopped after ${E2E_FLOW_MINUTES:-20} min; log: build/e2e/$(basename "$RUN_DIR")/$flow.log)" >>"$RESULTS"
  elif [ "$patrol_rc" -eq 0 ] && grep -q "Successful: 1" "$RUN_DIR/$flow.log"; then
    echo "$flow PASS" >>"$RESULTS"
  else
    echo "$flow FAIL (log: build/e2e/$(basename "$RUN_DIR")/$flow.log)" >>"$RESULTS"
  fi
  # Patrol nests each shot under <class>/<method>/<millis>_<tag>.png; keep just <tag>.png.
  if [ -d integration_test/screenshots ]; then
    mkdir -p "$RUN_DIR/$flow"
    find integration_test/screenshots -name '*.png' | while read -r png; do
      mv "$png" "$RUN_DIR/$flow/$(basename "$png" | sed -E 's/^[0-9]+_//')"
    done
    rm -rf integration_test/screenshots
  fi
  printf '   %s: %s\n' "$flow" "$(result "$flow")"
done

# --- 4. the verdict ----------------------------------------------------------
say "results (screenshots and logs: $RUN_DIR)"
fail=0
for flow in "${FLOWS[@]}"; do
  printf '%-18s %s\n' "$flow" "$(result "$flow")"
  [ "$(result "$flow")" = PASS ] || fail=1
done
exit $fail
