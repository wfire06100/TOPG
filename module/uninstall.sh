#!/system/bin/sh
# ======================================================================
#  COPG-VD  ::  global device spoofer
#  Spoof your device fingerprint and build: Zygisk, KernelSU/APatch/Magisk.
#
#  Copyright (C) 2026  VD171
#  SPDX-License-Identifier: Apache-2.0; Fork by VD171.
#
#  Site           : https://vd171.ru
#  Site           : https://vd.priv8.ru
#  Source         : https://github.com/VD171/COPG-VD
#  GitHub         : @VD171 https://github.com/VD171
#  XDA-Developers : https://xdaforums.com/m/vd171.4699873/
#  Telegram       : https://t.me/VD_Priv8
#  Channel        : https://t.me/Priv8_VD
#  Discord        : https://discord.com/users/1296831918989639721
#  E-mail         : vd.priv8@pm.me
# ======================================================================

rm -f /data/adb/COPG-VD/update.state
rm -f /data/adb/COPG-VD/update.log
rm -f /data/adb/COPG-VD/update.status
rm -f /data/adb/COPG-VD/COPG-VD.json.bak
rm -f /data/adb/COPG-VD/.force
rm -f /data/adb/COPG-VD/.update.*
rm -f /data/adb/COPG-VD.update.state /data/adb/COPG-VD.update.log
rm -f /data/adb/COPG-VD.json.bak /data/adb/.COPG-VD.update.*

# TOPG RKP component: remove the separate Zygisk module and every RKP artifact.
rm -rf /data/adb/modules/COPG-VD-RKP
rm -f /data/adb/COPG-VD/tee/rkp_spoof.prop
rm -f /data/adb/COPG-VD/tee/rkp.topg
rm -f /data/adb/COPG-VD/tee/rkp_targets.txt
rm -f /data/adb/COPG-VD/tee/rkp_whitelist.txt
rm -f /data/adb/COPG-VD/tee/rkp_real.prop
rm -f /data/adb/COPG-VD/tee/rkp.state
rm -f /data/adb/COPG-VD/tee/rkp.module
rm -f /data/adb/COPG-VD/tee/rkp.reboot
rm -f /data/adb/COPG-VD/tee/.rkp.*
