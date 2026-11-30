#!/system/bin/sh
# Copyright (C) 2026 wfire06100
# SPDX-License-Identifier: Apache-2.0
set -eu
umask 077
P=/data/adb/COPG-VD
D=$P/tee
S=/data/adb/tricky_store
M=${0%/*}
fail() { echo "status: $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || fail 'Root required'
cmd=${1:-status}; shift || true
case "$cmd" in
status)
 state=pending; pid=$(cat "$D/engine.pid" 2>/dev/null || true)
 case "$pid" in ''|*[!0-9]*) ;; *)
  if [ "$(cat "$D/boot.id" 2>/dev/null || true)" = "$(cat /proc/sys/kernel/random/boot_id)" ] && kill -0 "$pid" 2>/dev/null; then state=starting; tr '\000' ' ' < "/proc/$pid/cmdline" | grep -F -q "$M" && state=running; else state=stopped; fi ;;
 esac
 echo "engine=$state"
 echo "mode=$(cat "$D/keybox.mode" 2>/dev/null || echo personal)"
 echo "endpoint=$(cat "$D/keybox.endpoint" 2>/dev/null || true)"
 echo "migration=$(cat "$D/migration.state" 2>/dev/null || echo pending)"
 echo "keys=$(find "$D/persistent_keys" -type f 2>/dev/null | wc -l)"
 cat "$D/security_patch.txt" 2>/dev/null || true; exit 0 ;;
read-target) cat "$D/target.txt"; exit 0 ;;
logs) tail -n 100 "$D/runtime.log" 2>/dev/null || true; exit 0 ;;
esac
mkdir -p "$P"
exec 9>"$P/.tee.lock"
if command -v flock >/dev/null 2>&1; then flock -n 9 || fail Busy
else
 bb=''; for b in /data/adb/magisk/busybox /data/adb/ksu/bin/busybox /data/adb/ap/bin/busybox; do [ -x "$b" ] && bb=$b && break; done
 [ -n "$bb" ] || fail 'flock unavailable'
 "$bb" flock -n 9 || fail Busy
fi
T=$(mktemp -d "$P/.tee-tmp.XXXXXX")
trap 'rm -rf "$T"' EXIT HUP INT TERM
manifest() { (cd "$1" && find . -type f -exec sha256sum {} \; | LC_ALL=C sort); }
backup() { B=$P/tee-backups/$(date +%Y%m%d-%H%M%S)-$$; mkdir -p "$B"; chmod 700 "$P/tee-backups" "$B"; }
conflicts() {
 for dir in /data/adb/modules/* /data/adb/modules_update/*; do
  [ -f "$dir/module.prop" ] || continue
  [ "${dir##*/}" = COPG-VD ] && continue
  if grep -iE '^(id|name)=.*(tricky.?store|teesimulator|teesim|alwaysstrong|alwayswrong)' "$dir/module.prop" >/dev/null; then
   if [ "$1" = disable ]; then touch "$dir/disable"; echo "Disabled TEE conflict: ${dir##*/}"
   elif [ ! -e "$dir/disable" ] && [ ! -e "$dir/remove" ]; then fail "Enabled TEE conflict: ${dir##*/}"; fi
  fi
 done
}
init_data() {
 [ ! -e "$D/.initialized" ] || return 0
 [ ! -e "$D" ] || fail 'Unknown existing TOPG data; refusing overwrite'
 mkdir "$T/data"
 case "$(cat "$M/install.mode" 2>/dev/null || echo missing)" in
 migrate)
  [ -d "$S" ] && [ ! -L "$S" ] || fail 'Migration source missing or linked'
  [ -z "$(find "$S" ! -type f ! -type d -print)" ] || fail 'Links or special files require manual review'
  manifest "$S" > "$T/before"; backup; cp -a "$S" "$B/legacy"
  manifest "$S" > "$T/after"; manifest "$B/legacy" > "$T/copied"
  cmp -s "$T/before" "$T/after" && cmp -s "$T/before" "$T/copied" || fail 'Snapshot verification failed'
  cp -a "$B/legacy/." "$T/data/"; manifest "$T/data" > "$T/staged"
  cmp -s "$T/copied" "$T/staged" || fail 'Staging verification failed'
  echo migrated > "$T/data/migration.state" ;;
 clean) echo clean > "$T/data/migration.state" ;;
 *) fail 'Installation choice missing' ;;
 esac
 [ -f "$T/data/hbk" ] || head -c 32 /dev/urandom > "$T/data/hbk"
 for name in hbk boot_key.bin boot_hash.bin; do
  if [ -e "$T/data/$name" ]; then [ -f "$T/data/$name" ] && [ "$(wc -c < "$T/data/$name")" -eq 32 ] || fail "Invalid $name"; fi
 done
 [ -f "$T/data/keybox.xml" ] || cp "$M/default-keybox.xml" "$T/data/keybox.xml"
 [ -f "$T/data/target.txt" ] || cp "$M/default-target.txt" "$T/data/target.txt"
 rm -f "$T/data/reset.pending" "$T/data/boot.id" "$T/data/engine.pid"
 echo personal > "$T/data/keybox.mode"; touch "$T/data/.initialized"
 mv "$T/data" "$D"
}
sync_patch() {
 sp=$(grep -o '"SECURITY_PATCH"[[:space:]]*:[[:space:]]*"[^"]*"' "$P/COPG-VD.json" | head -n 1 | sed 's/.*:[[:space:]]*"\([^"]*\)"/\1/' || true)
 case "$sp" in
 ????-??-??) printf 'system=%s\nboot=%s\nvendor=%s\n' "$(echo "$sp" | tr -d '-' | cut -c1-6)" "$sp" "$sp" > "$T/patch" ;;
 *) printf 'system=prop\n' > "$T/patch" ;;
 esac
 chmod 600 "$T/patch"; mv "$T/patch" "$D/security_patch.txt"
}
valid_url() { printf '%s' "$1" | grep -qE '^https?://[A-Za-z0-9.-]+(:[0-9]+)?(/[A-Za-z0-9._~/%?&=+-]*)?$'; }
validate_keybox() {
 [ -s "$1" ] && [ "$(wc -c < "$1")" -le 49152 ] || fail 'Invalid keybox size'
 ! grep -qiE '<!DOCTYPE|<!ENTITY' "$1" || fail 'XML entities forbidden'
 for tag in AndroidAttestation Keybox PrivateKey Certificate; do grep -q "<$tag" "$1" || fail 'Invalid keybox structure'; done
 grep -q '</AndroidAttestation>' "$1" || fail 'Incomplete keybox'
}
fetch_keybox() {
 [ "$(cat "$D/keybox.mode")" = auto ] || fail 'Personal keybox protected'
 url=$(cat "$D/keybox.endpoint" 2>/dev/null || true); valid_url "$url" || fail 'Invalid mirror URL'
 if command -v curl >/dev/null 2>&1; then
  curl -fsSL --proto '=http,https' --proto-redir '=https' --connect-timeout 15 --max-time 60 --max-filesize 131072 "$url/key" -o "$T/download" || fail 'Download failed'
 elif command -v wget >/dev/null 2>&1; then timeout 60 wget -q -T 20 -O "$T/download" "$url/key" || fail 'Download failed'
 else fail 'curl or wget required'; fi
 [ "$(wc -c < "$T/download")" -le 131072 ] || fail 'Download too large'
 base64 -d < "$T/download" > "$T/keybox" || fail 'Invalid base64 payload'
 validate_keybox "$T/keybox"
 if cmp -s "$T/keybox" "$D/keybox.xml"; then echo unchanged; return; fi
 cp -p "$D/keybox.xml" "$D/keybox.previous.xml"; chmod 600 "$T/keybox"; mv "$T/keybox" "$D/keybox.xml"; echo updated
}
# Extract the RKP manufacturer (map[3]) from the active keybox certificate.
# Approach follows RKP-Mfr-Auto-Match: decode each certificate, locate the RKP
# provisioning extension OID 1.3.6.1.4.1.11129.2.1.30, then read the CBOR map
# entry with key 3.
parse_rkp_manufacturer() {
 awk '
 /-----BEGIN CERTIFICATE-----/{in_cert=1;buf="";next}
 /-----END CERTIFICATE-----/{if(in_cert){print buf;in_cert=0}next}
 in_cert{buf=buf $0}
 ' "$1" | while IFS= read -r b64; do
  [ -z "$b64" ] && continue
  res=$(printf '%s\n' "$b64" | base64 -d 2>/dev/null | od -An -tx1 -v | awk '
   function hex2dec(h, i,c,v){v=0;for(i=1;i<=length(h);i++){c=substr(h,i,1);v=v*16+index("0123456789abcdef",c)-1}return v}
   function read_uint(ai, n,val,k){if(ai<24)return ai;if(ai==24)n=1;else if(ai==25)n=2;else if(ai==26)n=4;else if(ai==27)n=8;else return -1;val=0;for(k=0;k<n;k++){if(pos>total)return -1;val=val*256+b[pos++]}return val}
   function skip_cbor( ib,mt,ai,len,k){if(pos>total)return 0;ib=b[pos++];mt=int(ib/32);ai=ib%32;if(mt==0||mt==1)return (read_uint(ai)>=0);if(mt==2||mt==3){len=read_uint(ai);if(len<0)return 0;pos+=len;return (pos<=total+1)}if(mt==4){len=read_uint(ai);if(len<0)return 0;for(k=0;k<len;k++)if(!skip_cbor())return 0;return 1}if(mt==5){len=read_uint(ai);if(len<0)return 0;for(k=0;k<len;k++){if(!skip_cbor())return 0;if(!skip_cbor())return 0}return 1}if(mt==6){if(read_uint(ai)<0)return 0;return skip_cbor()}if(mt==7){if(ai<24)return 1;if(ai==24)pos+=1;else if(ai==25)pos+=2;else if(ai==26)pos+=4;else if(ai==27)pos+=8;else return 0;return (pos<=total+1)}return 0}
   {for(i=1;i<=NF;i++)b[++total]=hex2dec(tolower($i))}
   END{
    split("6 10 43 6 1 4 1 214 121 2 1 30",oid," ")
    for(i=1;i<=total-15;i++){
     ok=1
     for(j=1;j<=12;j++)if(b[i+j-1]!=oid[j]+0){ok=0;break}
     if(!ok)continue
     pos=i+12
     if(pos+2<=total&&b[pos]==1&&b[pos+1]==1)pos+=3
     if(pos>total||b[pos]!=4)continue
     pos++
     lb=b[pos++]
     if(lb>=128)pos+=(lb-128)
     if(pos<=total&&b[pos]==4){pos++;lb=b[pos++];if(lb>=128)pos+=(lb-128)}
     if(pos>total)continue
     ib=b[pos++]
     if(int(ib/32)!=5)continue
     pairs=read_uint(ib%32)
     if(pairs<0)continue
     for(p=0;p<pairs;p++){
      if(pos>total)break
      kib=b[pos++];kmt=int(kib/32);kai=kib%32
      if(kmt==0){
       key=read_uint(kai)
       if(key==3){
        if(pos>total)break
        vib=b[pos++]
        if(int(vib/32)==3){
         vlen=read_uint(vib%32)
         if(vlen>0&&pos+vlen-1<=total){
          out=""
          for(c=0;c<vlen;c++)out=out sprintf("%c",b[pos+c])
          print "RKP:" out
          exit 0
         }
        }
        break
       } else {
        if(!skip_cbor())break
       }
      } else {
       pos--
       if(!skip_cbor())break
       if(!skip_cbor())break
      }
     }
    }
   }
  ')
  case "$res" in
   RKP:*) m="${res#RKP:}"; if [ -n "$m" ]; then printf '%s\n' "$m"; break; fi ;;
  esac
 done
}
apply_rkp_props() {
 [ "$(cat "$D/rkp_spoof.prop" 2>/dev/null || echo 0)" = "1" ] || return 0
 [ -s "$D/rkp_manufacturer.txt" ] || return 0
 m=$(cat "$D/rkp_manufacturer.txt")
 [ -n "$m" ] || return 0
 "$M/resetprop-rs" ro.product.manufacturer "$m" || true
 "$M/resetprop-rs" ro.product.manufacturer_for_attestation "$m" || true
}
case "$cmd" in
install)
 [ "${MODPATH:-}" = "${M%/tee}" ] || fail 'Invalid installation context'
 [ "${API:-0}" -ge 29 ] || fail 'Android 10 or newer required'
 case "${ARCH:-}" in arm64) abi=arm64-v8a;; arm) abi=armeabi-v7a;; x64) abi=x86_64;; *) fail 'Unsupported architecture';; esac
 for pair in 'classes.dex:classes.dex' 'daemon:daemon' "lib/$abi/libTEESimulator.so:libTEESimulator.so" "lib/$abi/libcertgen.so:libcertgen.so" "lib/$abi/libinject.so:inject" "lib/$abi/libsupervisor.so:supervisor" "bin/resetprop-$abi:resetprop-rs"; do
  unzip -p "$M/engine.zip" "${pair%:*}" > "$M/${pair##*:}" || fail 'Engine extraction failed'
  [ -s "$M/${pair##*:}" ] || fail 'Missing engine component'
 done
 chmod 755 "$M/daemon" "$M/inject" "$M/supervisor" "$M/resetprop-rs"
 if [ -f "$D/.initialized" ]; then mode=keep
 elif [ -e "$D" ]; then fail 'Unknown existing TOPG TEE directory'
 elif [ -d "$S" ] && [ -n "$(ls -A "$S")" ]; then
  echo 'Volume Up: Migrate existing data. Volume Down: Clean installation.'
  mode=''; deadline=$(( $(date +%s) + 30 ))
  while [ "$(date +%s)" -lt "$deadline" ]; do
   event=$(timeout 1 getevent -lc 1 2>/dev/null || true)
   case "$event" in *KEY_VOLUMEUP*DOWN*) mode=migrate; break;; *KEY_VOLUMEDOWN*DOWN*) mode=clean; break;; esac
  done
  [ -n "$mode" ] || fail 'No choice received; installation cancelled'
 else mode=clean; fi
 echo "$mode" > "$M/install.mode"; conflicts disable
 for dir in /data/adb/modules/*; do
  [ -f "$dir/module.prop" ] || continue
  if grep -iE '^(id|name)=.*(play.?integrity|integrity.?fix|pif)' "$dir/module.prop" >/dev/null; then echo "Review and uninstall PIF conflict: ${dir##*/}"; fi
 done
 echo 'Uninstall all PIF / Play Integrity Fix modules and other conflicting TEE managers after verifying migration. Do not delete their data first. Reboot required.'
 echo 'Migration and startup occur after reboot.' ;;
boot)
 conflicts check; init_data
 bootid=$(cat /proc/sys/kernel/random/boot_id)
 [ "$(cat "$D/boot.id" 2>/dev/null || true)" != "$bootid" ] || exit 0
 if [ -f "$D/reset.pending" ]; then backup; cp -a "$D" "$B/before-reset"; rm -rf "$D/persistent_keys"; rm -f "$D/reset.pending"; fi
 echo disable > "$D/boot_props_mode"; sync_patch
 apply_rkp_props
 chown -R 0:0 "$D"; find "$D" -type d -exec chmod 700 {} \;; find "$D" -type f -exec chmod 600 {} \;
 chcon -R u:object_r:adb_data_file:s0 "$D" || fail 'Cannot label TEE data'
 echo "$bootid" > "$D/boot.id"
 (exec 9>&-; cd "$M"; sleep 30; exec ./supervisor ./daemon "$M") >> "$D/runtime.log" 2>&1 &
 echo "$!" > "$D/engine.pid"
 (exec 9>&-; sleep 90; while true; do
  if [ "$(cat "$D/keybox.mode")" = auto ]; then sh "$M/tee_manager.sh" update >> "$D/update.log" 2>&1 || true; fi
  sleep 21600
 done) >/dev/null 2>&1 & ;;
*)
 [ -f "$D/.initialized" ] || fail 'Reboot to initialize TEE first'
 case "$cmd" in
 save-target)
  printf '%s' "${1:-}" | base64 -d > "$T/target" || fail 'Invalid encoding'
  [ "$(wc -c < "$T/target")" -le 49152 ] || fail 'Target too large'
  awk 'BEGIN {ok=1} /^[[:space:]]*($|#)/ {next} /^\[[A-Za-z0-9_.-]+\.xml\]$/ {next} /^[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)+[!?]?$/ {next} {ok=0} END {exit !ok}' "$T/target" || fail 'Invalid target entry'
  cp -p "$D/target.txt" "$D/target.bak"; chmod 600 "$T/target"; mv "$T/target" "$D/target.txt" ;;
 import)
  printf '%s' "${1:-}" | base64 -d > "$T/keybox" || fail 'Invalid encoding'; validate_keybox "$T/keybox"
  cp -p "$D/keybox.xml" "$D/keybox.previous.xml"; echo personal > "$D/keybox.mode"
  chmod 600 "$T/keybox"; mv "$T/keybox" "$D/keybox.xml" ;;
 configure)
  case "${1:-}" in personal|auto) ;; *) fail 'Invalid mode';; esac
  printf '%s' "${2:-}" | base64 -d > "$T/endpoint" || fail 'Invalid encoding'
  [ "$(wc -c < "$T/endpoint")" -le 2048 ] || fail 'URL too long'
  if [ "$1" = auto ]; then valid_url "$(cat "$T/endpoint")" || fail 'Invalid mirror URL'; fi
  mv "$T/endpoint" "$D/keybox.endpoint"; echo "$1" > "$D/keybox.mode" ;;
 update) fetch_keybox ;;
 rkp-status)
  echo "enabled=$(cat "$D/rkp_spoof.prop" 2>/dev/null || echo 0)"
  echo "manufacturer=$(cat "$D/rkp_manufacturer.txt" 2>/dev/null || true)"
  cat "$D/rkp_whitelist.txt" 2>/dev/null || true; exit 0 ;;
 rkp-toggle)
  current=$(cat "$D/rkp_spoof.prop" 2>/dev/null || echo 0)
  case "$current" in 1) next=0;; *) next=1;; esac
  printf '%s\n' "$next" > "$T/rkp"; chmod 600 "$T/rkp"; mv "$T/rkp" "$D/rkp_spoof.prop"
  if [ "$next" = 1 ]; then
   m=$(parse_rkp_manufacturer "$D/keybox.xml" || true)
   if [ -n "$m" ]; then printf '%s\n' "$m" > "$T/man"; chmod 600 "$T/man"; mv "$T/man" "$D/rkp_manufacturer.txt"; fi
  fi
  echo "rkp=$next"; exit 0 ;;
 rkp-whitelist)
  printf '%s' "${1:-}" | base64 -d > "$T/whitelist" || fail 'Invalid encoding'
  [ "$(wc -c < "$T/whitelist")" -le 65536 ] || fail 'Whitelist too large'
  awk 'BEGIN{ok=1} /^[[:space:]]*($|#)/{next} /^[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)+$/{next} {ok=0} END{exit !ok}' "$T/whitelist" || fail 'Invalid whitelist entry'
  chmod 600 "$T/whitelist"; mv "$T/whitelist" "$D/rkp_whitelist.txt"; echo 'Whitelist updated'; exit 0 ;;
 reset) [ "${1:-}" = CONFIRM ] || fail 'Confirmation required'; touch "$D/reset.pending"; echo 'Reset scheduled for next reboot with backup.' ;;
 *) fail 'Unknown operation' ;;
 esac ;;
esac
