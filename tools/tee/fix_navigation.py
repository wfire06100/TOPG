#!/usr/bin/env python3
# Copyright (C) 2026 wfire06100
# SPDX-License-Identifier: Apache-2.0
"""Integrate TEE into the shared tab controller of the current WebUI."""
import re
import sys
from pathlib import Path

SWITCH = r'''function switchTab(tabId, direction = null) {
    const tabs = ['about', 'devices', 'spoofing', 'system', 'tools', 'tee'];
    if (!tabs.includes(tabId)) return;
    const next = document.getElementById(`${tabId}-tab`);
    if (!next) return;
    const sb = document.getElementById('device-savebar');
    if (sb) sb.style.display = tabId === 'devices' ? '' : 'none';
    const current = currentTabId();
    if (current === tabId && next.classList.contains('active')) return;
    if (switchTab.pendingFrame != null) cancelAnimationFrame(switchTab.pendingFrame);
    switchTab.pendingFrame = null;
    activeOutput = null;

    for (const id of tabs) {
        const selected = id === tabId;
        const panel = document.getElementById(`${id}-tab`);
        if (panel) {
            panel.classList.toggle('active', selected);
            panel.style.display = selected ? 'block' : 'none';
            panel.style.transition = 'none';
            panel.style.transform = 'translateX(0)';
            panel.style.opacity = '0';
        }
        document.getElementById(`tab-${id}`)?.classList.toggle('active', selected);
    }
    const inferred = direction || (tabs.indexOf(tabId) > tabs.indexOf(current) ? 'left' : 'right');
    next.style.transform = inferred === 'left' ? 'translateX(100%)' : 'translateX(-100%)';
    void next.offsetHeight;
    switchTab.pendingFrame = requestAnimationFrame(() => {
        switchTab.pendingFrame = null;
        if (!next.classList.contains('active')) return;
        next.style.transition = 'transform 0.2s ease, opacity 0.2s ease';
        next.style.transform = 'translateX(0)';
        next.style.opacity = '1';
        next.scrollTop = 0;
        const container = document.getElementById('tab-container');
        if (container) container.scrollTop = 0;
        if (document.scrollingElement) document.scrollingElement.scrollTop = 0;
        if (typeof window.scrollTo === 'function') {
            window.scrollTo({ top: 0, left: 0, behavior: 'instant' });
        }
        if (tabId === 'devices') setTimeout(() => renderDeviceList(), 100);
        if (tabId === 'tools') checkRebootPending();
    });
    if (!navFromPop) { try { history.pushState({ tab: tabId }, ''); } catch (e) {} }
}'''

TAB_LINE = re.compile(r"^([ \t]*)const tabs = \[([^\]]*)\];", re.M)


def fix_initial_state(root):
    web = root / 'module/webroot'
    script = web / 'scripts.js'
    source = script.read_text()
    old = 'cat /data/adb/COPG-VD/update.status 2>/dev/null'
    new = 'if [ -e /data/adb/COPG-VD/update.status ]; then cat /data/adb/COPG-VD/update.status; fi'
    if source.count(old) != 1:
        raise RuntimeError('Optional update status read changed; review required')
    source = source.replace(old, new, 1)
    page = web / 'index.html'
    markup = page.read_text()
    hidden = '<div class="device-savebar" id="device-savebar" style="display:none">'
    if markup.count(hidden) != 1:
        raise RuntimeError('Initial savebar markup changed; review required')
    markup = markup.replace(hidden, '<div class="device-savebar" id="device-savebar">', 1)
    device = re.search(r'<div id="devices-tab"[^>]*>', markup)
    if device is None or not re.search(r'class="[^"]*\bactive\b', device.group()):
        raise RuntimeError('Device is not the opening panel; review required')
    script.write_text(source)
    page.write_text(markup)


def tab_names(inner):
    return [item.strip().strip('"').strip("'") for item in inner.split(',') if item.strip()]


def apply(root):
    script = root / 'module/webroot/scripts.js'
    tee = root / 'module/webroot/tee/tee.js'
    source = script.read_text()
    match = re.search(r'^function switchTab\([^)]*\)[^\n]*\{.*?^\}', source, re.M | re.S)
    if not match:
        raise RuntimeError('Shared navigation controller not found; review required')
    block = match.group()
    line = TAB_LINE.search(block)
    if not line:
        raise RuntimeError('Tab list not found in switchTab; review required')
    names = tab_names(line.group(2))
    if 'tee' not in names:
        old_tabs = line.group(0)
        new_tabs = old_tabs[:old_tabs.rindex(']')].rstrip() + ", 'tee'];"
        names.append('tee')
        replacement = SWITCH.replace("const tabs = ['about', 'devices', 'spoofing', 'system', 'tools', 'tee'];",
                                     new_tabs, 1)
        source = source[:match.start()] + replacement + source[match.end():]
        source = source.replace(old_tabs, new_tabs)
    elif names != ['about', 'devices', 'spoofing', 'system', 'tools', 'tee']:
        raise RuntimeError('TEE is not the last tab of the shared controller; review required')
    content = tee.read_text()
    handler = r"^ btn.addEventListener\('click',e=>\{e.stopImmediatePropagation\(\);.*?act\(status\);\},true\);$"
    matches = list(re.finditer(handler, content, re.M))
    if len(matches) == 1:
        content = re.sub(handler, " btn.addEventListener('click',()=>{switchTab('tee');act(status);});", content,
                         count=1, flags=re.M)
        tee.write_text(content)
    elif "switchTab('tee');act(status);" not in content:
        raise RuntimeError('TEE click handler changed')
    script.write_text(source)
    from about_popup import apply as apply_about_popup
    apply_about_popup(root)
    fix_initial_state(root)


if __name__ == '__main__':
    apply(Path(sys.argv[1] if len(sys.argv) > 1 else '.').resolve())
