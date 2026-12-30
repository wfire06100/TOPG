#!/system/bin/sh
# ======================================================================
#  COPG-VD  ::  pre-zygote hook (Android version decision)
#
#  Copyright (C) 2026  AlirezaParsi & VD171
#  SPDX-License-Identifier: AGPL-3.0-or-later
#  Fork by VD171.
#
#  Free software under the GNU AGPL v3 or later. NETWORK COPYLEFT: run a
#  modified version, even as a service, and you MUST offer its source.
#
#  Source         : https://github.com/VD171/COPG-VD
#  GitHub         : @VD171 https://github.com/VD171
# ======================================================================
# Modified for TOPG (2026-12-30): the incremental updater part of the upstream
# file is removed; only the Android version decision is kept.
# post-fs-data runs BEFORE zygote maps zygisk/<abi>.so. service.sh is late_start,
# too late for a decision that the library reads at start.

# The root manager runs module scripts with umask 0: without this, everything created here is world-writable.
umask 022

MODDIR=${0%/*}

# What Android version this boot may show, decided once and before anything reads it.
if [ -f "$MODDIR/version.sh" ]; then
	. "$MODDIR/version.sh"
	vp_boot
fi

exit 0
