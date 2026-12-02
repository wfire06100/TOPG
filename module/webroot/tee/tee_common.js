/* Copyright (C) 2026 wfire06100; SPDX-License-Identifier: Apache-2.0 */
(function () {
'use strict';
let sequence = 0;
let queue = Promise.resolve();
const quote = value => "'" + String(value).replace(/'/g, "'\\''") + "'";
function exec(command) {
 const task = queue.then(() => new Promise((resolve, reject) => {
  const callback = 'topg_tee_shared_' + Date.now() + '_' + (++sequence);
  let settled = false;
  const finish = (code, stdout, stderr) => {
   if (settled) return;
   settled = true;
   delete window[callback];
   if (String(code) === '0') resolve(stdout || '');
   else reject(new Error([stderr, stdout].filter(Boolean).join('\n').trim() || 'Root command failed: ' + code));
  };
  window[callback] = finish;
  try {
   if (typeof ksu === 'undefined' || typeof ksu.exec !== 'function') throw new Error(t('tee_error_bridge'));
   ksu.exec(command, '{}', callback);
  } catch (error) { finish(1, '', error && error.message || error); }
 }));
 queue = task.catch(() => undefined);
 return task;
}
function run(script, action, ...args) {
 return exec('sh ' + quote(script) + ' ' + [action, ...args].map(quote).join(' '));
}
function message(error) {
 const value = error && (error.message || error);
 return String(value || t('tee_error_unknown'));
}
function notify(node, value, kind) {
 if (!node) return;
 node.textContent = value == null ? '' : String(value);
 node.dataset.state = kind || 'info';
 node.setAttribute('role', kind === 'error' ? 'alert' : 'status');
 node.setAttribute('aria-live', kind === 'error' ? 'assertive' : 'polite');
}
async function withLoading(buttons, work) {
 const list = Array.from(buttons || []).filter(Boolean);
 const previous = list.map(button => [button, button.disabled, button.getAttribute('aria-busy')]);
 list.forEach(button => { button.disabled = true; button.setAttribute('aria-busy', 'true'); });
 try { return await work(); }
 finally {
  list.forEach(([button, disabled, busy]) => {
   button.disabled = disabled;
   if (busy === null) button.removeAttribute('aria-busy'); else button.setAttribute('aria-busy', busy);
  });
 }
}
window.TOPGTeeCommon = Object.freeze({ exec, run, quote, message, notify, withLoading, t: key => t(key) });
})();
