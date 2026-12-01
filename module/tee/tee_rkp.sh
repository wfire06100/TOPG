#!/system/bin/sh
# Copyright (C) 2026 wfire06100; SPDX-License-Identifier: Apache-2.0
# RKP manufacturer matching for TOPG. The map[3] extraction is adapted from the
# RKP matching module by Najip (GPL-3.0); licensing review pending.
set -eu
umask 077
M=${0%/*}
P=/data/adb/COPG-VD
D=$P/tee
KB=$D/keybox.xml
CONF=$D/rkp_spoof.prop
WL=$D/rkp_whitelist.txt
REAL=$D/rkp_real.prop
STATE=$D/rkp.state
TOPG_FILE=$D/rkp.topg
LOG=$P/update.log
PROP_MAIN=ro.product.manufacturer
PROP_ATT=ro.product.manufacturer_for_attestation
log() { printf '%s tee-rkp: %s\n' "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || echo boot)" "$*" >> "$LOG" 2>/dev/null || true; }
fail() { echo "status: $*" >&2; exit 1; }
err() { echo "status: $*" >&2; log "error: $*"; }
[ "$(id -u)" = 0 ] || fail 'Root required'
[ -d "$D" ] || fail 'Reboot to initialize TEE first'
cmd=${1:-status}; shift || true
BB=''
for b in /data/adb/ksu/bin/busybox /data/adb/magisk/busybox /data/adb/ap/bin/busybox; do
 [ -x "$b" ] && BB=$b && break
done
RP=''
for b in /data/adb/ksu/bin/resetprop /data/adb/magisk/resetprop /debug_ramdisk/resetprop /data/adb/ap/bin/resetprop "$M/resetprop-rs" "$(command -v resetprop 2>/dev/null || true)"; do
 [ -n "$b" ] && [ -x "$b" ] && RP=$b && break
done
b64d() { if command -v base64 >/dev/null 2>&1; then base64 -d; elif [ -n "$BB" ]; then "$BB" base64 -d; else return 127; fi; }
gp() { getprop "$1" 2>/dev/null || true; }
atomic() { t=$(mktemp "$D/.rkp.XXXXXX") || fail 'mktemp failed'; cat > "$t"; chmod 600 "$t"; mv -f "$t" "$1"; }
enabled() { [ -f "$CONF" ] && [ "$(tr -d ' \r\n' < "$CONF")" = 1 ]; }
state_get() { sed -n "s/^$1=//p" "$STATE" 2>/dev/null | head -n 1; }
real_get() { sed -n "s/^$1=//p" "$REAL" 2>/dev/null | head -n 1; }
write_state() { printf 'applied=%s\nsum=%s\nvalue=%s\n' "$1" "$2" "$3" | atomic "$STATE"; }
kb_sum() { cksum "$KB" 2>/dev/null | awk '{print $1 "-" $2}'; }
valid_value() { [ -n "$1" ] && [ "${#1}" -le 48 ] && ! printf '%s' "$1" | grep -q '[^A-Za-z0-9._ -]'; }

# Prints "RKP:<value>" from map[3] of the RKP provisioning extension, "RKP:" when
# the extension carries no value, nothing when the keybox is not RKP.
rkp_parse() {
  awk '
    {
      gsub(/\r/, "")
      while (length($0) > 0) {
        if (!in_cert) {
          p = index($0, "-----BEGIN CERTIFICATE-----")
          if (p == 0) break
          $0 = substr($0, p + 27)
          in_cert = 1
          buf = ""
        } else {
          p = index($0, "-----END CERTIFICATE-----")
          if (p > 0) {
            buf = buf substr($0, 1, p - 1)
            gsub(/[ \t\n]/, "", buf)
            print buf
            $0 = substr($0, p + 25)
            in_cert = 0
            buf = ""
          } else {
            buf = buf $0
            break
          }
        }
      }
    }
  ' "$1" | {
    rkp_seen=0
    while IFS= read -r b64; do
      [ -z "$b64" ] && continue
      res=$(printf '%s\n' "$b64" | b64d 2>/dev/null | od -An -tx1 -v | awk '
      function hex2dec(h,    i, c, v) {
        v = 0
        for (i = 1; i <= length(h); i++) {
          c = substr(h, i, 1)
          v = v * 16 + index("0123456789abcdef", c) - 1
        }
        return v
      }
      function read_uint(ai,    n, val, k) {
        if (ai < 24) return ai
        if (ai == 24) n = 1
        else if (ai == 25) n = 2
        else if (ai == 26) n = 4
        else if (ai == 27) n = 8
        else return -1
        val = 0
        for (k = 0; k < n; k++) {
          if (pos > total) return -1
          val = val * 256 + b[pos++]
        }
        return val
      }
      function skip_cbor(    ib, mt, ai, len, k) {
        if (pos > total) return 0
        ib = b[pos++]
        mt = int(ib / 32)
        ai = ib % 32
        if (mt == 0 || mt == 1) return (read_uint(ai) >= 0)
        if (mt == 2 || mt == 3) {
          len = read_uint(ai)
          if (len < 0) return 0
          pos += len
          return (pos <= total + 1)
        }
        if (mt == 4) {
          len = read_uint(ai)
          if (len < 0) return 0
          for (k = 0; k < len; k++) if (!skip_cbor()) return 0
          return 1
        }
        if (mt == 5) {
          len = read_uint(ai)
          if (len < 0) return 0
          for (k = 0; k < len; k++) {
            if (!skip_cbor()) return 0
            if (!skip_cbor()) return 0
          }
          return 1
        }
        if (mt == 6) {
          if (read_uint(ai) < 0) return 0
          return skip_cbor()
        }
        if (mt == 7) {
          if (ai < 24) return 1
          if (ai == 24) pos += 1
          else if (ai == 25) pos += 2
          else if (ai == 26) pos += 4
          else if (ai == 27) pos += 8
          else return 0
          return (pos <= total + 1)
        }
        return 0
      }
      {
        for (i = 1; i <= NF; i++) b[++total] = hex2dec(tolower($i))
      }
      END {
        # OID 1.3.6.1.4.1.11129.2.1.30 (RKP Provisioning Information)
        split("6 10 43 6 1 4 1 214 121 2 1 30", oid, " ")
        found_rkp = 0
        for (i = 1; i <= total - 15; i++) {
          ok = 1
          for (j = 1; j <= 12; j++) {
            if (b[i + j - 1] != oid[j] + 0) { ok = 0; break }
          }
          if (!ok) continue
          found_rkp = 1
          pos = i + 12
          if (pos + 2 <= total && b[pos] == 1 && b[pos+1] == 1) pos += 3
          if (pos > total || b[pos] != 4) continue
          pos++
          if (pos > total) continue
          lb = b[pos++]
          if (lb >= 128) pos += (lb - 128)
          if (pos <= total && b[pos] == 4) {
            pos++
            lb = b[pos++]
            if (lb >= 128) pos += (lb - 128)
          }
          if (pos > total) continue
          ib = b[pos++]
          if (int(ib / 32) != 5) continue
          pairs = read_uint(ib % 32)
          if (pairs < 0) continue
          for (p = 0; p < pairs; p++) {
            if (pos > total) break
            kib = b[pos++]
            kmt = int(kib / 32)
            kai = kib % 32
            if (kmt == 0) {
              key = read_uint(kai)
              if (key == 3) {
                if (pos > total) break
                vib = b[pos++]
                if (int(vib / 32) == 3) {
                  vlen = read_uint(vib % 32)
                  if (vlen > 0 && pos + vlen - 1 <= total) {
                    out = ""
                    for (c = 0; c < vlen; c++) out = out sprintf("%c", b[pos + c])
                    print "RKP:" out
                    exit 0
                  }
                }
                break
              } else {
                if (!skip_cbor()) break
              }
            } else {
              pos--
              if (!skip_cbor()) break
              if (!skip_cbor()) break
            }
          }
        }
        if (found_rkp) print "RKP:"
      }
    ')
      case "$res" in
        RKP:*)
          m="${res#RKP:}"
          if [ -n "$m" ]; then
            printf 'RKP:%s\n' "$m"
            exit 0
          fi
          rkp_seen=1
          ;;
      esac
    done
    if [ "$rkp_seen" = "1" ]; then
      printf 'RKP:\n'
    fi
    exit 0
  }
}

IS_RKP=0
VALUE=''
keybox_value() {
 IS_RKP=0; VALUE=''
 [ -s "$KB" ] || return 0
 out=$(rkp_parse "$KB" 2>/dev/null | head -n 1 || true)
 case "$out" in
  RKP:*)
   IS_RKP=1
   m=$(printf '%s' "${out#RKP:}" | tr -d '\r\n\t' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
   if valid_value "$m"; then VALUE=$m; fi ;;
 esac
}

save_real() {
 a=$(gp "$PROP_MAIN"); b=$(gp "$PROP_ATT")
 [ "$a" = "$VALUE" ] && a=$(real_get "$PROP_MAIN")
 [ "$b" = "$VALUE" ] && b=$(real_get "$PROP_ATT")
 printf '%s=%s\n%s=%s\n' "$PROP_MAIN" "$a" "$PROP_ATT" "$b" | atomic "$REAL"
}

restore() {
 if [ "$(state_get applied)" != 1 ]; then rm -f "$TOPG_FILE"; return 0; fi
 if [ -z "$RP" ]; then err 'resetprop not found'; return 1; fi
 if [ -f "$REAL" ]; then
  while IFS='=' read -r k v || [ -n "$k" ]; do
   case "$k" in
    "$PROP_MAIN") [ -z "$v" ] || "$RP" -n "$k" "$v" 2>/dev/null || true ;;
    "$PROP_ATT") if [ -n "$v" ]; then "$RP" -n "$k" "$v" 2>/dev/null || true; else "$RP" --delete "$k" 2>/dev/null || true; fi ;;
   esac
  done < "$REAL"
 fi
 [ ! -f "$M/../service.sh" ] || sh "$M/../service.sh" --props-only >/dev/null 2>&1 || true
 rm -f "$TOPG_FILE" "$REAL"
 write_state 0 "$(kb_sum)" ''
 log 'restored original manufacturer props'
}

apply_now() {
 if ! enabled; then restore; return; fi
 keybox_value
 sum=$(kb_sum)
 if [ -z "$VALUE" ]; then
  restore || return 1
  write_state 0 "$sum" ''
  if [ -s "$KB" ]; then log 'skipped: keybox has no RKP manufacturer (map[3])'; else log 'skipped: no keybox'; fi
  return 0
 fi
 if [ -z "$RP" ]; then write_state 0 "$sum" ''; err 'resetprop not found'; return 1; fi
 save_real
 for p in "$PROP_MAIN" "$PROP_ATT"; do
  [ "$(gp "$p")" = "$VALUE" ] || "$RP" -n "$p" "$VALUE" 2>/dev/null || { write_state 0 "$sum" ''; err "resetprop failed: $p"; return 1; }
 done
 printf '%s\n' "$VALUE" | atomic "$TOPG_FILE"
 write_state 1 "$sum" "$VALUE"
 log "applied manufacturer=$VALUE keybox=$sum"
}

needed() {
 ap=$(state_get applied)
 if ! enabled; then [ "$ap" = 1 ]; return; fi
 cur=$(kb_sum)
 if [ -z "$cur" ]; then [ "$ap" = 1 ]; return; fi
 [ "$(state_get sum)" = "$cur" ] || return 0
 if [ "$ap" = 1 ]; then
  m=$(state_get value)
  [ "$(gp "$PROP_MAIN")" = "$m" ] && [ "$(gp "$PROP_ATT")" = "$m" ] && return 1
  return 0
 fi
 return 1
}

show_status() {
 keybox_value
 if enabled; then e=1; else e=0; fi
 ap=$(state_get applied); [ -n "$ap" ] || ap=0
 if [ -s "$KB" ]; then k=present; else k=missing; fi
 printf 'enabled=%s\nkeybox=%s\nrkp=%s\nmanufacturer=%s\napplied=%s\nprop_manufacturer=%s\nprop_attestation=%s\n' \
  "$e" "$k" "$IS_RKP" "$VALUE" "$ap" "$(gp "$PROP_MAIN")" "$(gp "$PROP_ATT")"
}

. "$M/tee_lock.sh"
lock() { tee_lock_acquire "$D/.rkp.lock" "$1" || exit "$?"; }

case "$cmd" in
status) show_status ;;
read-whitelist) cat "$WL" 2>/dev/null || true ;;
save-whitelist)
 lock 5
 tmp=$(mktemp "$D/.rkp.XXXXXX"); trap 'rm -f "$tmp"' EXIT HUP INT TERM
 printf '%s' "${1:-}" | b64d > "$tmp" || fail 'Invalid encoding'
 [ "$(wc -c < "$tmp")" -le 49152 ] || fail 'Whitelist too large'
 awk 'BEGIN {ok=1} /^[[:space:]]*($|#)/ {next} /^[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)+$/ {next} {ok=0} END {exit !ok}' "$tmp" || fail 'Invalid package entry'
 chmod 600 "$tmp"; mv -f "$tmp" "$WL"; echo saved ;;
enable) lock 5; printf '1\n' | atomic "$CONF"; apply_now; show_status ;;
disable) lock 5; printf '0\n' | atomic "$CONF"; apply_now; show_status ;;
apply)
 if [ "${1:-}" = --if-needed ]; then
  needed || exit 0
  tee_lock_acquire "$D/.rkp.lock" 0 || exit 0
  needed || exit 0
 else
  lock 5
 fi
 apply_now ;;
*) fail 'Unknown RKP operation' ;;
esac
