import assert from 'node:assert/strict';
import { test } from 'node:test';
import { normalizeBackgroundOnly, normalizeConfig } from '../packages/bridge/src/config.mjs';
import { obuChild } from '../packages/bridge/src/engines/native.mjs';
import { BadInput, checkBackgroundOnly } from '../packages/bridge/src/session.mjs';

test('normalizeBackgroundOnly supports boolean and per-target toggles', () => {
  assert.deepEqual(normalizeBackgroundOnly(undefined), { browser: false, desktop: false });
  assert.deepEqual(normalizeBackgroundOnly(true), { browser: true, desktop: true });
  assert.deepEqual(normalizeBackgroundOnly(false), { browser: false, desktop: false });
  assert.deepEqual(normalizeBackgroundOnly({ browser: true }), { browser: true, desktop: false });
  assert.deepEqual(normalizeBackgroundOnly({ browser: true, desktop: false }), { browser: true, desktop: false });
  assert.deepEqual(normalizeBackgroundOnly({ desktop: true }), { browser: false, desktop: true });
  assert.throws(() => normalizeBackgroundOnly({ unknown: true }), /unknown key/);
  assert.throws(() => normalizeBackgroundOnly({ browser: 'yes' }), /must be a boolean/);
  assert.throws(() => normalizeBackgroundOnly('browser'), /boolean or an object/);
});

test('backgroundOnly enforces browser and desktop independently', () => {
  const browserOnly = { browser: true, desktop: false };
  // Blocks browser focus-stealing via cdp, call, and run_action_plan
  assert.throws(
    () => checkBackgroundOnly(browserOnly, 'tabs', 'cdp', { method: 'Page.bringToFront' }),
    BadInput
  );
  assert.throws(
    () => checkBackgroundOnly(browserOnly, 'tabs', 'cdp', { method: 'Target.activateTarget' }),
    BadInput
  );
  assert.throws(
    () => checkBackgroundOnly(browserOnly, 'tabs', 'call', { method: 'executeCdp', params: { method: 'Page.bringToFront' } }),
    BadInput
  );
  assert.throws(
    () => checkBackgroundOnly(browserOnly, 'tabs', 'run_action_plan', { script: 'open-tab https://example.com\ncdp Page.bringToFront {}' }),
    BadInput
  );
  // Ignores comments in action plan and allows normal CDP + desktop global clicks (e.g. Citrix VDI)
  assert.doesNotThrow(() =>
    checkBackgroundOnly(browserOnly, 'tabs', 'run_action_plan', { script: '# never Page.bringToFront\npage-info' })
  );
  assert.doesNotThrow(() =>
    checkBackgroundOnly(browserOnly, 'tabs', 'cdp', { method: 'Runtime.evaluate', params: { expression: '1+1' } })
  );
  assert.doesNotThrow(() =>
    checkBackgroundOnly(browserOnly, 'apps', 'click', { app: 'com.citrix.receiver.icaviewer.mac', click_method: 'global' })
  );

  // Desktop-only blocks global click but allows browser focus
  const desktopOnly = { browser: false, desktop: true };
  assert.throws(
    () => checkBackgroundOnly(desktopOnly, 'apps', 'click', { app: 'com.example.App', click_method: 'global' }),
    BadInput
  );
  assert.doesNotThrow(() =>
    checkBackgroundOnly(desktopOnly, 'apps', 'click', { app: 'com.example.App', click_method: 'sky_click' })
  );
  assert.doesNotThrow(() =>
    checkBackgroundOnly(desktopOnly, 'tabs', 'cdp', { method: 'Page.bringToFront' })
  );
});

test('autoFocusEmulation config forwards --auto-focus-emulation to open-browser-use', () => {
  const base = { tabs: { engine: 'open-browser-use', browser: 'brave' } };
  const offCfg = normalizeConfig(base, { appsSupported: false });
  assert.equal(offCfg.autoFocusEmulation, false);
  assert.ok(!obuChild(offCfg, 'test', 'sess-1').args.includes('--auto-focus-emulation'));

  const onCfg = normalizeConfig({ ...base, autoFocusEmulation: true }, { appsSupported: false });
  assert.equal(onCfg.autoFocusEmulation, true);
  assert.ok(obuChild(onCfg, 'test', 'sess-1').args.includes('--auto-focus-emulation'));

  assert.throws(
    () => normalizeConfig({ ...base, autoFocusEmulation: 'yes' }, { appsSupported: false }),
    /autoFocusEmulation must be a boolean/
  );
});
