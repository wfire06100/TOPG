#!/system/bin/sh
# Copyright (C) 2026 wfire06100; SPDX-License-Identifier: Apache-2.0
# Installs or disables the RKP Zygisk component, shipped as a separate Zygisk module. The Zygisk
# backend detection is adapted from the RKP matching module by Najip (GPL-3.0); licensing review pending.
set -eu
umask 077
M=${0%/*}
P=/data/adb/COPG-VD
D=$P/tee
CONF=$D/rkp_spoof.prop
MARK=$D/rkp.module
REBOOT=$D/rkp.reboot
LOG=$P/update.log
SRC=$M/rkp-module
ID=COPG-VD-RKP
DST=/data/adb/modules/$ID
log() { printf '%s tee-rkp: %s\n' "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || echo boot)" "$*" >> "$LOG" 2>/dev/null || true; }
fail() { echo "status: $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || fail 'Root required'
[ -d "$D" ] || fail 'Reboot to initialize TEE first'
cmd=${1:-status}; shift || true
enabled() { [ -f "$CONF" ] && [ "$(tr -d ' \r\n' < "$CONF")" = 1 ]; }
boot_id() { cat /proc/sys/kernel/random/boot_id 2>/dev/null || true; }
module_state() {
 if [ -f "$DST/module.prop" ] && [ ! -e "$DST/disable" ] && [ ! -e "$DST/remove" ]; then echo enabled
 elif [ -f "$DST/module.prop" ]; then echo disabled
 else echo missing; fi
}

detect_zygisk_backend() {
  # 1. Built-in NyaZygisk in SukiSU Nova
  if [ -x /data/adb/ksud ] && [ ! -f /data/adb/ksu/zygisk.json ] && [ ! -f /data/adb/ksu/bin/folkzygisk ]; then
    zs=$(/data/adb/ksud zygisk status 2>/dev/null || true)
    if printf '%s\n' "$zs" | grep -qiE '"(enabled|fully_active|zygote_injected)"[[:space:]]*:[[:space:]]*true|^[[:space:]]*(enabled|active)[[:space:]]*:[[:space:]]*(true|yes|on|1)\b'; then
      echo "NyaZygisk (built-in)"
      return
    fi
  fi

  # 2. Known external Zygisk provider modules
  for pair in \
    "rezygisk|ReZygisk" \
    "zygisksu|Zygisk Next" \
    "brezygisk|BreZygisk" \
    "BreZygisk|BreZygisk" \
    "neozygisk|NeoZygisk" \
    "nyazygisk|NyaZygisk" \
    "yukizygisk|YukiZygisk" \
    "nextzygisk|NextZygisk" \
    "NextZygisk|NextZygisk"
  do
    id="${pair%%|*}"
    label="${pair#*|}"
    d="/data/adb/modules/$id"
    if [ -d "$d" ] && [ ! -f "$d/disable" ] && [ ! -f "$d/remove" ]; then
      mname=""
      [ -f "$d/module.prop" ] && mname=$(grep -iE '^name=' "$d/module.prop" 2>/dev/null | head -n 1 | cut -d= -f2- | tr -d '\r' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
      echo "${mname:-$label}"
      return
    fi
  done

  # 3. Built-in Magisk Zygisk
  if command -v magisk >/dev/null 2>&1; then
    ZVAL=$(magisk --sqlite "SELECT value FROM settings WHERE key='zygisk';" 2>/dev/null | sed 's/.*=//' || true)
    if [ "$ZVAL" = "1" ]; then
      echo "Magisk Zygisk"
      return
    fi
  fi

  # 4. Built-in FolkZygisk in FinaSU
  if [ -f /data/adb/ksu/zygisk.json ] && grep -qE '"enabled"[[:space:]]*:[[:space:]]*true' /data/adb/ksu/zygisk.json 2>/dev/null; then
    echo "FolkZygisk (built-in)"
    return
  fi

  # 5. Built-in YukiZygisk in YukiSU
  if [ -x /data/adb/ksud ]; then
    yz=$(/data/adb/ksud yzctl status --json 2>/dev/null || true)
    if printf '%s\n' "$yz" | grep -qiE '"(enabled|feature_enabled|injected)"[[:space:]]*:[[:space:]]*true|"zygote"[[:space:]]*:[[:space:]]*"injected"'; then
      echo "YukiZygisk (built-in)"
      return
    fi
  fi
  if [ -f /data/adb/ksu/yukizygisk/yzconfig.json ] && grep -qE '"enabled"[[:space:]]*:[[:space:]]*true' /data/adb/ksu/yukizygisk/yzconfig.json 2>/dev/null; then
    echo "YukiZygisk (built-in)"
    return
  fi

  # 6. Generic external Zygisk provider scan (consumer modules ship a zygisk/ folder)
  for d in /data/adb/modules/*; do
    [ -d "$d" ] || continue
    [ -f "$d/disable" ] && continue
    [ -f "$d/remove" ] && continue
    [ -d "$d/zygisk" ] && continue
    bname="${d##*/}"
    mname=""
    [ -f "$d/module.prop" ] && mname=$(grep -iE '^name=' "$d/module.prop" 2>/dev/null | head -n 1 | cut -d= -f2- | tr -d '\r' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
    for f in "$d"/lib64/libzygisk*.so "$d"/lib/libzygisk*.so "$d"/bin/*zygisk* "$d"/zygiskd; do
      if [ -f "$f" ]; then
        echo "${mname:-$bname}"
        return
      fi
    done
    case "$(printf '%s %s' "$bname" "$mname" | tr 'A-Z' 'a-z')" in
      *zygisk*)
        echo "${mname:-$bname}"
        return
        ;;
    esac
  done

  # 7. Runtime daemon fallback
  for proc in zygiskd zygiskd64 zygiskd32 zn-daemon folkzygisk nyazygiskd yukizygiskd; do
    if pidof "$proc" >/dev/null 2>&1; then
      echo "Zygisk (active)"
      return
    fi
  done
  echo ""
}

signature() { grep '^versionCode=' "$M/../module.prop" 2>/dev/null | head -n 1 || true; }

sync_module() {
 [ -f "$SRC/module.prop" ] || return 0
 if enabled; then want=1; else want=0; fi
 sig="$want|$(signature)|$(module_state)"
 [ "$(cat "$MARK" 2>/dev/null || true)" != "$sig" ] || return 0
 if [ "$want" = 1 ]; then
  need=0
  [ -f "$DST/module.prop" ] || need=1
  for f in "$SRC"/zygisk/*.so; do
   [ -f "$f" ] || continue
   cmp -s "$f" "$DST/zygisk/${f##*/}" 2>/dev/null || need=1
  done
  if [ "$need" = 1 ]; then
   mkdir -p "$DST/zygisk"
   cp -f "$SRC/module.prop" "$DST/module.prop"
   cp -f "$SRC"/zygisk/*.so "$DST/zygisk/"
   chmod 755 "$DST" "$DST/zygisk"
   chmod 644 "$DST/module.prop" "$DST"/zygisk/*.so
   chcon -R u:object_r:system_file:s0 "$DST" 2>/dev/null || true
   boot_id > "$REBOOT"
   log 'RKP Zygisk module installed; reboot required'
  fi
  rm -f "$DST/disable" "$DST/remove"
 elif [ "$(module_state)" = enabled ]; then
  touch "$DST/disable"
  log 'RKP Zygisk module disabled'
 fi
 t=$(mktemp "$D/.rkp.XXXXXX"); printf '%s\n' "$want|$(signature)|$(module_state)" > "$t"; chmod 600 "$t"; mv -f "$t" "$MARK"
}

. "$M/tee_lock.sh"
case "$cmd" in
status)
 if [ "$(cat "$REBOOT" 2>/dev/null || true)" = "$(boot_id)" ] && [ -n "$(boot_id)" ]; then r=1; else r=0; fi
 printf 'zygisk=%s\nmodule=%s\nreboot=%s\n' "$(detect_zygisk_backend)" "$(module_state)" "$r" ;;
sync)
 tee_lock_acquire "$D/.rkp-module.lock" 3 || exit 0
 sync_module ;;
*) fail 'Unknown RKP module operation' ;;
esac
