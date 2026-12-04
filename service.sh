#!/system/bin/sh
# ==============================================================================
# Hyper Charging+ v2.1 (Redmi Note 11 Pro 4G viva Edition)
# Hardware: MediaTek Helio G96 (MT6781) | 5000mAh | 67W Xiaomi Turbo Charge
# Compatible with: Magisk, KernelSU, APatch
# ==============================================================================

# Robust MODDIR resolution
MODDIR="${0%/*}"
[ "$MODDIR" = "$0" ] || [ -z "$MODDIR" ] && MODDIR="/data/adb/modules/hypercharging"

if [ -d "/sdcard/Android" ]; then
  LOG_FILE="/sdcard/hyper_charge.log"
else
  mkdir -p /data/adb/hypercharge 2>/dev/null
  LOG_FILE="/data/adb/hypercharge/hyper_charge.log"
fi
MAX_LOG_SIZE=102400

# Wait for Android boot completed
until [ "$(getprop sys.boot_completed)" = "1" ]; do
  sleep 2
done

# Initialize log
echo "$(date '+%Y-%m-%d %H:%M:%S') - Hyper Charging+ viva initialized" > "$LOG_FILE"

# Guarantee companion APK version & permissions (handles recovery/TWRP flash)
sleep 2
EXPECTED_VC=$(grep -E '^versionCode=' "$MODDIR/module.prop" 2>/dev/null | cut -d= -f2 | tr -d ' \r\n')
[ -z "$EXPECTED_VC" ] && EXPECTED_VC=25
INSTALLED_VC=$(dumpsys package com.hypercharge.service 2>/dev/null | grep -m1 'versionCode=' | sed -n 's/.*versionCode=\([0-9]*\).*/\1/p')
if [ "$INSTALLED_VC" != "$EXPECTED_VC" ]; then
  pm install -r -g "$MODDIR/system/app/HyperChargingService/HyperChargeService.apk" >/dev/null 2>&1
fi
pm grant com.hypercharge.service android.permission.POST_NOTIFICATIONS 2>/dev/null
pm grant com.hypercharge.service android.permission.FOREGROUND_SERVICE 2>/dev/null
appops set com.hypercharge.service POST_NOTIFICATION allow 2>/dev/null
dumpsys deviceidle whitelist +com.hypercharge.service 2>/dev/null

# ------------------------------------------------------------------------------
# User Configuration
# ------------------------------------------------------------------------------
CONFIG_FILE="/data/adb/hypercharge/config.prop"
MAX_CHARGE_LIMIT=100
RECHARGE_THRESHOLD=94
MAX_TEMP_CUTOFF=480
RESTORE_TEMP=440
GAME_BYPASS_ENABLED=1

load_config() {
  if [ -f "$CONFIG_FILE" ]; then
    _VAL=$(grep -E '^MAX_CHARGE_LIMIT=' "$CONFIG_FILE" | cut -d= -f2 | tr -d ' \r\n')
    [ -n "$_VAL" ] && [ "$_VAL" -ge 60 ] && [ "$_VAL" -le 100 ] && MAX_CHARGE_LIMIT="$_VAL"
    
    _VAL=$(grep -E '^RECHARGE_THRESHOLD=' "$CONFIG_FILE" | cut -d= -f2 | tr -d ' \r\n')
    [ -n "$_VAL" ] && [ "$_VAL" -ge 50 ] && [ "$_VAL" -le 98 ] && RECHARGE_THRESHOLD="$_VAL"
    
    _VAL=$(grep -E '^MAX_TEMP_CUTOFF=' "$CONFIG_FILE" | cut -d= -f2 | tr -d ' \r\n')
    [ -n "$_VAL" ] && [ "$_VAL" -ge 420 ] && [ "$_VAL" -le 520 ] && MAX_TEMP_CUTOFF="$_VAL"

    _VAL=$(grep -E '^RESTORE_TEMP=' "$CONFIG_FILE" | cut -d= -f2 | tr -d ' \r\n')
    [ -n "$_VAL" ] && [ "$_VAL" -ge 380 ] && [ "$_VAL" -le 460 ] && RESTORE_TEMP="$_VAL"

    _VAL=$(grep -E '^GAME_BYPASS_ENABLED=' "$CONFIG_FILE" | cut -d= -f2 | tr -d ' \r\n')
    [ -n "$_VAL" ] && GAME_BYPASS_ENABLED="$_VAL"
  fi

  # Cross-validate thresholds to prevent micro-cycling or invalid thermal ranges
  if [ "$RECHARGE_THRESHOLD" -ge "$MAX_CHARGE_LIMIT" ]; then
    RECHARGE_THRESHOLD=$((MAX_CHARGE_LIMIT - 5))
    [ "$RECHARGE_THRESHOLD" -lt 50 ] && RECHARGE_THRESHOLD=50
  fi
  if [ "$RESTORE_TEMP" -ge "$MAX_TEMP_CUTOFF" ]; then
    RESTORE_TEMP=$((MAX_TEMP_CUTOFF - 20))
    [ "$RESTORE_TEMP" -lt 380 ] && RESTORE_TEMP=380
  fi
}
load_config

# Battery capacity locked to Redmi Note 11 Pro 4G specification
BATTERY_CAPACITY_MAH=5000

# ------------------------------------------------------------------------------
# 67W Xiaomi Turbo Current Profiles (uA) - Battery-Side Charge Current
# ------------------------------------------------------------------------------
TURBO_CURRENT=11500000    # 11.5A Full 67W Turbo (< 41.0°C)
HIGH_CURRENT=8500000      # 8.5A High Speed (41.0°C - 42.9°C)
BALANCED_CURRENT=6500000  # 6.5A Balanced (43.0°C - 44.4°C)
WARM_CURRENT=4800000      # 4.8A Warm (44.5°C - 45.9°C)
COOLING_CURRENT=3000000   # 3.0A Cooling (46.0°C - 47.4°C)
THROTTLE_CURRENT=1500000  # 1.5A Safety Cap (47.5°C - 47.9°C)

# Taper limits based on battery percentage (CC -> CV curve)
CAP_0_49_CURRENT=11500000   # 0%  - 49%: 11.5A (67W Peak CC)
CAP_50_69_CURRENT=9000000   # 50% - 69%: 9.0A  (Mid CC)
CAP_70_79_CURRENT=7200000   # 70% - 79%: 7.2A  (Late CC)
CAP_80_89_CURRENT=5500000   # 80% - 89%: 5.5A  (Early CV)
CAP_90_94_CURRENT=4000000   # 90% - 94%: 4.0A  (Mid CV)
CAP_95_98_CURRENT=2500000   # 95% - 98%: 2.5A  (Late CV)
TRICKLE_CURRENT=1200000     # 99% - 100%: 1.2A (Saturation Trickle)

# ------------------------------------------------------------------------------
# State Variables
# ------------------------------------------------------------------------------
LAST_MODE="DISCONNECTED"
NOTIF_ACTIVE=0
TEMP_CUTOFF=0
CHARGING_STOPPED=0
FULL_SINCE=0
FULL_CHARGE_STOP_DELAY=120
LAST_TIER=""
LAST_CAP=0
LAST_TEMP_C=0
LAST_CUR_MA=0
LAST_BROADCAST_TIME=0
LAST_BROADCAST_MODE=""
LAST_BROADCAST_APP=""
BYPASS_START=0
BYPASS_LIMIT_REACHED=0
BYPASS_MAX_SECONDS=14400
BYPASS_MIN_BATTERY=20
CACHED_FG_PKG=""
CACHED_FG_LABEL=""
LOG_COUNTER=0
HAS_APK=0

[ -f "$MODDIR/game_list.sh" ] && . "$MODDIR/game_list.sh"
[ -f "/data/adb/hypercharge/custom_games.txt" ] && GAME_PACKAGES="$GAME_PACKAGES $(cat /data/adb/hypercharge/custom_games.txt 2>/dev/null)"
GAME_PACKAGES=" $(echo "$GAME_PACKAGES" | tr '\r\n\t' '   ') "

get_uptime_sec() {
  _UP=""
  [ -r /proc/uptime ] && IFS= read -r _UP < /proc/uptime 2>/dev/null
  echo "${_UP%%.*}"
}

write_node() { [ -e "$1" ] && echo "$2" > "$1" 2>/dev/null; }
read_node() {
  _RN_VAL=""
  if [ -r "$1" ]; then
    IFS= read -r _RN_VAL < "$1" 2>/dev/null
  fi
  echo "$_RN_VAL"
}

# Probe existing battery-side current nodes only (never overwrite USB/AC input_current_limit)
EXISTING_CURRENT_NODES=""
for _N in \
  /sys/class/power_supply/battery/current_max \
  /sys/class/power_supply/battery/constant_charge_current_max \
  /sys/class/power_supply/battery/batt_tune_fast_charge_current \
  /sys/class/power_supply/main/current_max \
  /sys/class/power_supply/main/constant_charge_current_max \
  /sys/devices/platform/charger/fast_charge_current \
  /sys/devices/platform/charger/constant_charge_current
do
  [ -e "$_N" ] && EXISTING_CURRENT_NODES="$EXISTING_CURRENT_NODES $_N"
done

EXISTING_THERMAL_NODES=""
for _N in \
  /sys/class/power_supply/battery/thermal_charge_level \
  /sys/class/power_supply/battery/thermal_input_current_limit \
  /sys/class/power_supply/battery/charge_control_limit \
  /sys/class/power_supply/battery/system_temp_level
do
  [ -e "$_N" ] && EXISTING_THERMAL_NODES="$EXISTING_THERMAL_NODES $_N"
done

EXISTING_ONLINE_NODES=""
for _N in \
  /sys/class/power_supply/usb/online \
  /sys/class/power_supply/ac/online \
  /sys/class/power_supply/charger/online \
  /sys/class/power_supply/main/online \
  /sys/class/power_supply/mtk-master-charger/online \
  /sys/class/power_supply/usb/present
do
  [ -e "$_N" ] && EXISTING_ONLINE_NODES="$EXISTING_ONLINE_NODES $_N"
done

EXISTING_CABLE_NODES=""
for _N in \
  /sys/class/power_supply/usb/online \
  /sys/class/power_supply/ac/online \
  /sys/class/power_supply/mtk-master-charger/online \
  /sys/class/power_supply/charger/online
do
  [ -e "$_N" ] && EXISTING_CABLE_NODES="$EXISTING_CABLE_NODES $_N"
done

read_node_fb() {
  for _N in "$@"; do
    _V=$(read_node "$_N")
    if [ -n "$_V" ]; then
      echo "$_V"
      return
    fi
  done
}

# ------------------------------------------------------------------------------
# MediaTek MT6781 Fast Charge Unlocks (Xiaomi Specific)
# ------------------------------------------------------------------------------
enable_mtk_fastcharge() {
  write_node /sys/class/power_supply/battery/fast_charge 1
  write_node /sys/class/power_supply/battery/device/fast_charge 1
  write_node /sys/class/power_supply/battery/charging_enabled 1
  write_node /sys/class/power_supply/battery/battery_charging_enabled 1
  write_node /sys/devices/platform/charger/charging_enabled 1
  write_node /sys/class/power_supply/battery/input_current_limited 0
  write_node /sys/class/power_supply/battery/step_charging_enabled 0
  write_node /sys/class/power_supply/battery/thermal_charge_level 0
  write_node /sys/class/power_supply/battery/thermal_input_current_limit 0
  write_node /sys/class/power_supply/battery/charge_control_limit 0
  write_node /sys/class/power_supply/battery/system_temp_level 0
  write_node /sys/class/power_supply/battery/sub_charger_fast_charge 1
  write_node /sys/class/power_supply/battery/input_suspend 0
  write_node /sys/class/power_supply/usb/input_suspend 0
  write_node /sys/class/power_supply/main/input_suspend 0
  if [ -f /proc/mtk_battery_cmd/current_cmd ]; then
    echo 0 0 > /proc/mtk_battery_cmd/current_cmd 2>/dev/null
  fi
}

apply_current() {
  _TARGET="$1"
  for _CN in $EXISTING_CURRENT_NODES; do
    echo "$_TARGET" > "$_CN" 2>/dev/null
  done
}

stop_charging() {
  write_node /sys/class/power_supply/battery/input_suspend 1
  write_node /sys/class/power_supply/main/input_suspend 1
  write_node /sys/class/power_supply/battery/charging_enabled 0
  if [ -f /proc/mtk_battery_cmd/current_cmd ]; then
    echo 0 1 > /proc/mtk_battery_cmd/current_cmd 2>/dev/null
  fi
}

start_charging() {
  write_node /sys/class/power_supply/battery/input_suspend 0
  write_node /sys/class/power_supply/usb/input_suspend 0
  write_node /sys/class/power_supply/main/input_suspend 0
  write_node /sys/class/power_supply/battery/charging_enabled 1
  write_node /sys/class/power_supply/battery/battery_charging_enabled 1
  if [ -f /proc/mtk_battery_cmd/current_cmd ]; then
    echo 0 0 > /proc/mtk_battery_cmd/current_cmd 2>/dev/null
  fi
  enable_mtk_fastcharge
}

# ------------------------------------------------------------------------------
# Notification Lifecycle (Direct Root Execution)
# ------------------------------------------------------------------------------
check_companion_apk() {
  if pm path com.hypercharge.service >/dev/null 2>&1; then
    HAS_APK=1
  else
    HAS_APK=0
  fi
}
check_companion_apk

start_notification_service() {
  [ "$HAS_APK" = "1" ] || return 0
  am start-foreground-service --user 0 \
    -n com.hypercharge.service/.ChargeNotificationService \
    --es mode "NORMAL" \
    --ei temp "${TEMP_C:-30}" \
    --ei battery "${CAP:-50}" \
    --ei current "${CUR_MA:-0}" >/dev/null 2>&1
  NOTIF_ACTIVE=1
}

stop_notification_service() {
  [ "$HAS_APK" = "1" ] || { NOTIF_ACTIVE=0; LAST_BROADCAST_MODE="DISCONNECTED"; return 0; }
  am stopservice --user 0 -n com.hypercharge.service/.ChargeNotificationService >/dev/null 2>&1
  am stopservice --user 0 -n com.hypercharge.service/.NotificationService >/dev/null 2>&1
  NOTIF_ACTIVE=0
  LAST_BROADCAST_MODE="DISCONNECTED"
}

send_notification_update() {
  [ "$HAS_APK" = "1" ] || return 0
  _MODE="$1"
  _TEMP_C="$2"
  _BAT="$3"
  _CUR_MA="$4"
  _APP_NAME="${5:-}"
  _REMAINING="${6:-0}"
  _TIME_LEFT="${7:-0}"

  am start-foreground-service --user 0 \
    -n com.hypercharge.service/.ChargeNotificationService \
    --es mode "$_MODE" \
    --ei temp "$_TEMP_C" \
    --ei battery "$_BAT" \
    --ei current "${_CUR_MA:-0}" \
    --es appname "${_APP_NAME:-}" \
    --ei remaining "${_REMAINING:-0}" \
    --ei timeleft "${_TIME_LEFT:-0}" >/dev/null 2>&1

  NOTIF_ACTIVE=1
}

send_notification_throttled() {
  _MODE="$1"
  _TEMP_C="$2"
  _BAT="$3"
  _CUR_MA="$4"
  _APP_NAME="${5:-}"
  _REMAINING="${6:-0}"
  _INTERVAL="${7:-4}"

  _TIME_SINCE=$((NOW - LAST_BROADCAST_TIME))
  if [ "$_MODE" != "$LAST_BROADCAST_MODE" ] || \
     [ "$_BAT" != "$LAST_CAP" ] || \
     [ "$_TEMP_C" != "$LAST_TEMP_C" ] || \
     [ "$_APP_NAME" != "$LAST_BROADCAST_APP" ] || \
     [ "$_TIME_SINCE" -ge "$_INTERVAL" ]; then
    send_notification_update "$_MODE" "$_TEMP_C" "$_BAT" "$_CUR_MA" "$_APP_NAME" "$_REMAINING" "0"
    LAST_CAP="$_BAT"
    LAST_TEMP_C="$_TEMP_C"
    LAST_CUR_MA="$_CUR_MA"
    LAST_BROADCAST_APP="$_APP_NAME"
    LAST_BROADCAST_TIME="$NOW"
    LAST_BROADCAST_MODE="$_MODE"
  fi
}

# ------------------------------------------------------------------------------
# Hardware Query Helpers
# ------------------------------------------------------------------------------
is_screen_on() {
  dumpsys power 2>/dev/null | grep -qE 'mWakefulness=Awake|mWakefulnessRaw=Awake'
}

get_foreground_pkg() {
  # Priority 1: dumpsys activity (fastest & ignores volume sliders/overlays)
  _PKG=$(dumpsys activity activities 2>/dev/null | grep -m1 -E "topResumedActivity|mResumedActivity" | grep -oE '[a-z][a-zA-Z0-9_]*(\.[a-zA-Z0-9_]+)+/' | cut -d/ -f1)
  # Priority 2: dumpsys window mCurrentFocus
  if [ -z "$_PKG" ]; then
    _PKG=$(dumpsys window 2>/dev/null | grep -m1 "mCurrentFocus" | grep -oE '[a-z][a-zA-Z0-9_]*(\.[a-zA-Z0-9_]+)+/' | cut -d/ -f1)
  fi
  # Priority 3: fallback
  if [ -z "$_PKG" ]; then
    _PKG=$(dumpsys window 2>/dev/null | grep -E "mCurrentFocus|mFocusedApp" | head -1 | grep -oE '[a-z][a-zA-Z0-9_]*(\.[a-zA-Z0-9_]+)+' | head -1)
  fi
  echo "$_PKG"
}

get_app_label() {
  _PKG="$1"
  [ -z "$_PKG" ] && echo "" && return
  if [ "$_PKG" = "$CACHED_FG_PKG" ] && [ -n "$CACHED_FG_LABEL" ]; then
    echo "$CACHED_FG_LABEL"
    return
  fi
  _LABEL=$(echo "$_PKG" | awk -F. '{print $NF}')
  CACHED_FG_PKG="$_PKG"
  CACHED_FG_LABEL="$_LABEL"
  echo "$_LABEL"
}

is_pkg_game() {
  [ -z "$1" ] && return 1
  case "$GAME_PACKAGES" in
    *" $1 "*) return 0 ;;
    *) return 1 ;;
  esac
}

# Clean cleanup on exit
_exit_handler() {
  stop_notification_service
  start_charging
  exit 0
}
trap '_exit_handler' EXIT TERM INT HUP

# Initial cleanup of any stuck previous states
stop_notification_service

# ==============================================================================
# Main Event Loop
# ==============================================================================
while true; do
  NOW=$(get_uptime_sec)
  [ -z "$NOW" ] && NOW=0

  # Log maintenance every ~100 loops
  LOG_COUNTER=$((LOG_COUNTER + 1))
  if [ "$LOG_COUNTER" -ge 100 ]; then
    LOG_COUNTER=0
    load_config
    check_companion_apk
    if [ "$LOG_FILE" != "/sdcard/hyper_charge.log" ] && [ -d "/sdcard/Android" ]; then
      cat "$LOG_FILE" >> /sdcard/hyper_charge.log 2>/dev/null
      LOG_FILE="/sdcard/hyper_charge.log"
    fi
    if [ -f "$LOG_FILE" ]; then
      LOG_SIZE=$(wc -c < "$LOG_FILE" 2>/dev/null)
      [ -n "$LOG_SIZE" ] && [ "$LOG_SIZE" -gt "$MAX_LOG_SIZE" ] && \
        echo "$(date '+%Y-%m-%d %H:%M:%S') - Log rotated" > "$LOG_FILE"
    fi
  fi

  # 1. Accurately detect power source: DISCONNECTED | USB_PC | AC_CHARGER
  POWER_SOURCE="DISCONNECTED"
  USB_ON=0

  for _N in $EXISTING_ONLINE_NODES; do
    _OV=""
    IFS= read -r _OV < "$_N" 2>/dev/null
    if [ "$_OV" = "1" ]; then
      USB_ON=1
      break
    fi
  done

  if [ "$USB_ON" = "0" ]; then
    _BSTAT=$(read_node /sys/class/power_supply/battery/status)
    if [ "$_BSTAT" = "Charging" ] || [ "$_BSTAT" = "charging" ]; then
      USB_ON=1
    fi
  fi

  _DUMPSYS_BAT=""
  if [ "$USB_ON" = "0" ]; then
    _DUMPSYS_BAT=$(dumpsys battery 2>/dev/null)
    if echo "$_DUMPSYS_BAT" | grep -qiE 'AC powered: true|USB powered: true|Wireless powered: true'; then
      USB_ON=1
    fi
  fi

  # Sanity check: If current is actively discharging (negative), verify cable
  if [ "$USB_ON" = "1" ]; then
    CUR_RAW=$(read_node_fb /sys/class/power_supply/battery/current_now /sys/class/power_supply/bms/current_now)
    if [ -n "$CUR_RAW" ] && [ "${CUR_RAW#-}" != "$CUR_RAW" ]; then
      _CABLE_ON=0
      for _CN in $EXISTING_CABLE_NODES; do
        _CV=""
        IFS= read -r _CV < "$_CN" 2>/dev/null
        if [ "$_CV" = "1" ]; then
          _CABLE_ON=1
          break
        fi
      done
      [ "$_CABLE_ON" = "0" ] && USB_ON=0
    fi
  fi

  if [ "$USB_ON" = "1" ]; then
    _AC_ON=$(read_node /sys/class/power_supply/ac/online)
    _USB_TYPE=$(read_node_fb /sys/class/power_supply/usb/real_type /sys/class/power_supply/usb/type)
    if [ "$_AC_ON" = "1" ]; then
      POWER_SOURCE="AC_CHARGER"
    else
      case "$_USB_TYPE" in
        *DCP*|*PD*|*HVDCP*|*PPS*|*PE*|*MI_TURBO*|*FAST*|*APPLE*|*AFC*|*QC*)
          POWER_SOURCE="AC_CHARGER"
          ;;
        USB|USB_CDP|SDP|CDP)
          POWER_SOURCE="USB_PC"
          ;;
        *)
          if [ "$LAST_MODE" = "GAME" ] || [ "$CHARGING_STOPPED" = "1" ] || [ "$TEMP_CUTOFF" = "1" ]; then
            POWER_SOURCE="AC_CHARGER"
          else
            [ -z "$_DUMPSYS_BAT" ] && _DUMPSYS_BAT=$(dumpsys battery 2>/dev/null)
            if echo "$_DUMPSYS_BAT" | grep -qiE 'AC powered: true|Wireless powered: true'; then
              POWER_SOURCE="AC_CHARGER"
            elif echo "$_DUMPSYS_BAT" | grep -qi 'USB powered: true'; then
              POWER_SOURCE="USB_PC"
            else
              POWER_SOURCE="AC_CHARGER"
            fi
          fi
          ;;
      esac
    fi
  fi

  # ----------------------------------------------------------------------------
  # UNPLUGGED STATE: Immediate Dismissal & Deep Sleep
  # ----------------------------------------------------------------------------
  if [ "$POWER_SOURCE" = "DISCONNECTED" ]; then
    if [ "$NOTIF_ACTIVE" = "1" ] || [ "$LAST_MODE" != "DISCONNECTED" ]; then
      stop_notification_service
      LAST_MODE="DISCONNECTED"
      LAST_TIER=""
      CHARGING_STOPPED=0
      TEMP_CUTOFF=0
      FULL_SINCE=0
      BYPASS_START=0
      BYPASS_LIMIT_REACHED=0
      echo "$(date '+%H:%M:%S') - Cable disconnected: notification dismissed, entering sleep mode" >> "$LOG_FILE"
    fi

    # When unplugged: Sleep 10s. No dumpsys. Allows CPU Deep Sleep!
    sleep 10
    continue
  fi

  # ----------------------------------------------------------------------------
  # USB PC STATE: Passive Mode (Keep ADB / Mirroring / Audio 100% Stable)
  # ----------------------------------------------------------------------------
  if [ "$POWER_SOURCE" = "USB_PC" ]; then
    if [ "$LAST_MODE" != "USB_PC" ]; then
      if [ "$LAST_MODE" = "GAME" ] || [ "$CHARGING_STOPPED" = "1" ] || [ "$TEMP_CUTOFF" = "1" ]; then
        write_node /sys/class/power_supply/battery/input_suspend 0
        write_node /sys/class/power_supply/usb/input_suspend 0
        write_node /sys/class/power_supply/main/input_suspend 0
        write_node /sys/class/power_supply/battery/charging_enabled 1
      fi
      LAST_MODE="USB_PC"
      LAST_TIER=""
      CHARGING_STOPPED=0
      TEMP_CUTOFF=0
      FULL_SINCE=0
      BYPASS_START=0
      BYPASS_LIMIT_REACHED=0
      echo "$(date '+%H:%M:%S') - USB PC connected (ADB/Data mode: charging engine paused)" >> "$LOG_FILE"
    fi

    TEMP_RAW=$(read_node_fb /sys/class/power_supply/battery/temp /sys/class/power_supply/bms/temp)
    [ -z "$TEMP_RAW" ] && TEMP_RAW=300
    if [ "$TEMP_RAW" -gt 10000 ]; then
      TEMP_TENTHS=$((TEMP_RAW / 100))
    elif [ "$TEMP_RAW" -lt 100 ]; then
      TEMP_TENTHS=$((TEMP_RAW * 10))
    else
      TEMP_TENTHS="$TEMP_RAW"
    fi
    TEMP_C=$((TEMP_TENTHS / 10))
    CAP=$(read_node_fb /sys/class/power_supply/battery/capacity /sys/class/power_supply/bms/capacity)
    [ -z "$CAP" ] && CAP=50

    send_notification_throttled "USB" "$TEMP_C" "$CAP" "0" "" "0" "15"
    sleep 5
    continue
  fi

  # ----------------------------------------------------------------------------
  # PLUGGED IN STATE (AC_CHARGER): Active Fast Charging & Monitoring
  # ----------------------------------------------------------------------------
  if [ "$LAST_MODE" = "DISCONNECTED" ] || [ "$LAST_MODE" = "USB_PC" ]; then
    echo "$(date '+%H:%M:%S') - AC Charger connected (67W Viva Engine)" >> "$LOG_FILE"
    start_charging
    LAST_MODE="NORMAL"
    LAST_BROADCAST_TIME=0
  fi

  # Read Temperature with Auto-Scaling (supports milli-Celsius & tenths)
  TEMP_RAW=$(read_node_fb /sys/class/power_supply/battery/temp /sys/class/power_supply/bms/temp)
  [ -z "$TEMP_RAW" ] && TEMP_RAW=300

  if [ "$TEMP_RAW" -gt 10000 ]; then
    TEMP_TENTHS=$((TEMP_RAW / 100))
  elif [ "$TEMP_RAW" -lt 100 ]; then
    TEMP_TENTHS=$((TEMP_RAW * 10))
  else
    TEMP_TENTHS="$TEMP_RAW"
  fi
  TEMP_C=$((TEMP_TENTHS / 10))
  TEMP_DEC=$((TEMP_TENTHS % 10))

  # Read Capacity (%)
  CAP=$(read_node_fb /sys/class/power_supply/battery/capacity /sys/class/power_supply/bms/capacity)
  [ -z "$CAP" ] && CAP=50

  # Read Current (mA)
  CUR_RAW=$(read_node_fb /sys/class/power_supply/battery/current_now /sys/class/power_supply/bms/current_now)
  [ -z "$CUR_RAW" ] && CUR_RAW=0
  CUR_ABS=${CUR_RAW#-}
  if [ "$CUR_ABS" -lt 20000 ] && [ "$CUR_ABS" -gt 0 ]; then
    CUR_ABS=$((CUR_ABS * 1000))
  fi
  CUR_MA=$((CUR_ABS / 1000))

  # Estimated Time to Full (minutes)
  TIME_REMAINING=0
  if [ "$CUR_MA" -gt 200 ] && [ "$CAP" -lt "$MAX_CHARGE_LIMIT" ]; then
    REMAINING_MAH=$(( (MAX_CHARGE_LIMIT - CAP) * BATTERY_CAPACITY_MAH / 100 ))
    TIME_REMAINING=$(( REMAINING_MAH * 60 / CUR_MA ))
    [ "$TIME_REMAINING" -gt 240 ] && TIME_REMAINING=240
  fi

  # ----------------------------------------------------------------------------
  # Safety 1: Thermal Cutoff & Restore
  # ----------------------------------------------------------------------------
  if [ "$TEMP_TENTHS" -ge "$MAX_TEMP_CUTOFF" ]; then
    if [ "$TEMP_CUTOFF" = "0" ]; then
      stop_charging
      TEMP_CUTOFF=1
      echo "$(date '+%H:%M:%S') - CRITICAL TEMP: ${TEMP_C}.${TEMP_DEC}°C! Charging stopped" >> "$LOG_FILE"
    fi
    send_notification_throttled "OVERHEAT" "$TEMP_C" "$CAP" "0" "" "0" "15"
    sleep 3
    continue
  elif [ "$TEMP_CUTOFF" = "1" ]; then
    if [ "$TEMP_TENTHS" -le "$RESTORE_TEMP" ]; then
      start_charging
      TEMP_CUTOFF=0
      echo "$(date '+%H:%M:%S') - Temperature restored to ${TEMP_C}.${TEMP_DEC}°C. Resuming charging" >> "$LOG_FILE"
    else
      send_notification_throttled "OVERHEAT" "$TEMP_C" "$CAP" "0" "" "0" "15"
      sleep 3
      continue
    fi
  fi

  # ----------------------------------------------------------------------------
  # Safety 2: 100% Full Charge & Anti Micro-Cycling Protection
  # ----------------------------------------------------------------------------
  if [ "$CAP" -ge "$MAX_CHARGE_LIMIT" ]; then
    if [ "$FULL_SINCE" -eq 0 ]; then
      FULL_SINCE="$NOW"
      echo "$(date '+%H:%M:%S') - Reached max limit (${CAP}%). Starting stop timer" >> "$LOG_FILE"
    fi
    if [ $((NOW - FULL_SINCE)) -ge "$FULL_CHARGE_STOP_DELAY" ]; then
      if [ "$CHARGING_STOPPED" = "0" ]; then
        stop_charging
        CHARGING_STOPPED=1
        echo "$(date '+%H:%M:%S') - Full charge reached: charging safely stopped to preserve battery" >> "$LOG_FILE"
      fi
      send_notification_throttled "FULL" "$TEMP_C" "$CAP" "0" "" "0" "30"
      sleep 3
      continue
    fi
  else
    FULL_SINCE=0
    # Anti micro-cycling: Do NOT recharge at 99%! Wait until threshold (e.g. 94%)
    if [ "$CHARGING_STOPPED" = "1" ]; then
      if [ "$CAP" -le "$RECHARGE_THRESHOLD" ]; then
        start_charging
        CHARGING_STOPPED=0
        echo "$(date '+%H:%M:%S') - Battery dropped to ${CAP}% (<= ${RECHARGE_THRESHOLD}%). Resuming charge" >> "$LOG_FILE"
      else
        send_notification_throttled "FULL" "$TEMP_C" "$CAP" "0" "" "0" "30"
        sleep 3
        continue
      fi
    fi
  fi

  # ----------------------------------------------------------------------------
  # Mode 3: Game Bypass Mode (MediaTek Hardware Suspend)
  # ----------------------------------------------------------------------------
  FG_PKG=""
  IS_GAME_NOW=0
  if [ "$GAME_BYPASS_ENABLED" = "1" ] && [ "$CAP" -gt "$BYPASS_MIN_BATTERY" ] && is_screen_on; then
    FG_PKG=$(get_foreground_pkg)
    if is_pkg_game "$FG_PKG"; then
      IS_GAME_NOW=1
    fi
  fi

  if [ "$IS_GAME_NOW" = "1" ] && [ "$BYPASS_LIMIT_REACHED" = "0" ]; then
    FG_LABEL=$(get_app_label "$FG_PKG")

    if [ "$LAST_MODE" != "GAME" ]; then
      echo "$(date '+%H:%M:%S') - Entering Game Bypass for $FG_LABEL ($FG_PKG)" >> "$LOG_FILE"
      stop_charging
      LAST_MODE="GAME"
      BYPASS_START="$NOW"
    fi

    BYPASS_ELAPSED=$((NOW - BYPASS_START))
    if [ "$BYPASS_ELAPSED" -ge "$BYPASS_MAX_SECONDS" ]; then
      echo "$(date '+%H:%M:%S') - Bypass limit (${BYPASS_MAX_SECONDS}s) reached. Restoring charging" >> "$LOG_FILE"
      start_charging
      LAST_MODE="NORMAL"
      LAST_TIER=""
      BYPASS_LIMIT_REACHED=1
      sleep 1
    else
      BYPASS_MIN_LEFT=$(( (BYPASS_MAX_SECONDS - BYPASS_ELAPSED) / 60 ))
      [ "$BYPASS_MIN_LEFT" -lt 0 ] && BYPASS_MIN_LEFT=0
      send_notification_throttled "GAME" "$TEMP_C" "$CAP" "$CUR_MA" "$FG_LABEL" "$BYPASS_MIN_LEFT" "15"
      sleep 2
      continue
    fi
  else
    [ "$IS_GAME_NOW" = "0" ] && BYPASS_LIMIT_REACHED=0
    if [ "$LAST_MODE" = "GAME" ]; then
      echo "$(date '+%H:%M:%S') - Exiting Game Bypass. Restoring 67W charging" >> "$LOG_FILE"
      start_charging
      LAST_MODE="NORMAL"
      LAST_TIER=""
      sleep 1
    fi
  fi

  # ----------------------------------------------------------------------------
  # Mode 4: 67W Turbo Thermal Ladder with State Machine Hysteresis (0.8°C anti-flap)
  # ----------------------------------------------------------------------------
  determine_tier() {
    _T="$1"
    _P="$2"
    case "$_P" in
      TURBO)
        [ "$_T" -ge 410 ] && echo "HIGH" && return
        echo "TURBO"
        ;;
      HIGH)
        [ "$_T" -lt 402 ] && echo "TURBO" && return
        [ "$_T" -ge 430 ] && echo "BALANCED" && return
        echo "HIGH"
        ;;
      BALANCED)
        [ "$_T" -lt 422 ] && echo "HIGH" && return
        [ "$_T" -ge 445 ] && echo "WARM" && return
        echo "BALANCED"
        ;;
      WARM)
        [ "$_T" -lt 437 ] && echo "BALANCED" && return
        [ "$_T" -ge 460 ] && echo "COOLING" && return
        echo "WARM"
        ;;
      COOLING)
        [ "$_T" -lt 452 ] && echo "WARM" && return
        [ "$_T" -ge 475 ] && echo "THROTTLE" && return
        echo "COOLING"
        ;;
      THROTTLE)
        [ "$_T" -lt 467 ] && echo "COOLING" && return
        echo "THROTTLE"
        ;;
      *)
        if [ "$_T" -lt 410 ]; then echo "TURBO"
        elif [ "$_T" -lt 430 ]; then echo "HIGH"
        elif [ "$_T" -lt 445 ]; then echo "BALANCED"
        elif [ "$_T" -lt 460 ]; then echo "WARM"
        elif [ "$_T" -lt 475 ]; then echo "COOLING"
        else echo "THROTTLE"
        fi
        ;;
    esac
  }

  TARGET_TIER=$(determine_tier "$TEMP_TENTHS" "$LAST_TIER")
  case "$TARGET_TIER" in
    TURBO)    TARGET_CUR=$TURBO_CURRENT ;;
    HIGH)     TARGET_CUR=$HIGH_CURRENT ;;
    BALANCED) TARGET_CUR=$BALANCED_CURRENT ;;
    WARM)     TARGET_CUR=$WARM_CURRENT ;;
    COOLING)  TARGET_CUR=$COOLING_CURRENT ;;
    THROTTLE) TARGET_CUR=$THROTTLE_CURRENT ;;
    *)        TARGET_CUR=$BALANCED_CURRENT ;;
  esac

  # Battery percentage tapering (CC -> CV curve)
  if [ "$CAP" -ge 99 ]; then
    PCT_CUR=$TRICKLE_CURRENT
  elif [ "$CAP" -ge 95 ]; then
    PCT_CUR=$CAP_95_98_CURRENT
  elif [ "$CAP" -ge 90 ]; then
    PCT_CUR=$CAP_90_94_CURRENT
  elif [ "$CAP" -ge 80 ]; then
    PCT_CUR=$CAP_80_89_CURRENT
  elif [ "$CAP" -ge 70 ]; then
    PCT_CUR=$CAP_70_79_CURRENT
  elif [ "$CAP" -ge 50 ]; then
    PCT_CUR=$CAP_50_69_CURRENT
  else
    PCT_CUR=$CAP_0_49_CURRENT
  fi
  [ "$TARGET_CUR" -gt "$PCT_CUR" ] && TARGET_CUR=$PCT_CUR

  # Apply parameters: log tier switch + continuous enforcement against mi_thermald
  if [ "$TARGET_TIER" != "$LAST_TIER" ]; then
    echo "$(date '+%H:%M:%S') - Tier switch: $LAST_TIER -> $TARGET_TIER ($((TARGET_CUR/1000))mA @ ${TEMP_C}.${TEMP_DEC}°C)" >> "$LOG_FILE"
    LAST_TIER="$TARGET_TIER"
    enable_mtk_fastcharge
  fi
  for _TN in $EXISTING_THERMAL_NODES; do
    echo 0 > "$_TN" 2>/dev/null
  done
  apply_current "$TARGET_CUR"

  # Send notification update (throttled to avoid IPC spam)
  send_notification_throttled "NORMAL" "$TEMP_C" "$CAP" "$CUR_MA" "" "$TIME_REMAINING" "4"

  # Steady fast-charging polling interval (1 second for real-time mi_thermald suppression)
  sleep 1
done
