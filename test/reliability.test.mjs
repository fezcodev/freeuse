import assert from 'node:assert/strict';
import { test } from 'node:test';
import { normalizeBackgroundOnly, normalizeConfig } from '../packages/bridge/src/config.mjs';
import { obuChild } from '../packages/bridge/src/engines/native.mjs';
import { BadInput, Session, buildBridgeHeader, buildObuInstructions, checkBackgroundOnly } from '../packages/bridge/src/session.mjs';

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
  // Naming an iframe changes nothing
  for (const method of ['Page.bringToFront', 'Target.activateTarget']) {
    for (const [name, args] of [
      ['cdp', { tab_id: 1, frame_id: 'f', method }],
      ['call', { method: 'executeCdp', params: { target: { tabId: 1, frameId: 'f' }, method } }],
      ['run_action_plan', { script: `cdp ${method} --tab-id 1 --frame-id f` }],
    ]) assert.throws(() => checkBackgroundOnly(browserOnly, 'tabs', name, args), BadInput);
  }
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

test('MCP instructions adapt to backgroundOnly, autoFocusEmulation, and desktop settings', async () => {
  const cfg = normalizeConfig({
    tabs: { engine: 'open-browser-use', browser: 'brave' },
    backgroundOnly: { browser: true, desktop: false },
    autoFocusEmulation: true,
  }, { appsSupported: false });

  const session = new Session(cfg, 'test', {
    start: async () => ({
      dead: false,
      tools: [{ name: 'open_tab', inputSchema: { type: 'object', properties: {} } }],
      instructions: '',
      close: async () => {},
    }),
  });
  try {
    const ins = await session.instructions();
    assert.match(ins, /through FreeUse; there is no app control here/);
    assert.match(ins, /Browser backgroundOnly is enabled/);
    assert.match(ins, /autoFocusEmulation is enabled/);
    assert.match(ins, /enabled automatically on open_tab and claim_tab/);
    assert.match(ins, /5 minutes without a call .* send cdp Emulation\.setFocusEmulationEnabled \{enabled: true\} for it yourself/);
    assert.match(ins, /close_tab/);
    assert.match(ins, /timeout_ms up to 20000/);
    assert.match(ins, /animates the on-page cursor automatically/);
    assert.match(ins, /Only these four tools run side by side/);
    assert.match(ins, /page_info with frames: true lists them.* Pass an id as frame_id to cdp/);
  } finally {
    await session.close();
  }

  const desktopCfg = normalizeConfig({
    apps: { engine: 'open-computer-use', allow: ['com.citrix.receiver.icaviewer.mac'] },
    tabs: { engine: 'open-browser-use', browser: 'brave' },
    backgroundOnly: { browser: false, desktop: true },
    autoFocusEmulation: false,
  }, { appsSupported: true });
  const header = buildBridgeHeader(desktopCfg);
  assert.match(header, /Apps you may control: com\.citrix\.receiver\.icaviewer\.mac/);
  assert.match(header, /Desktop backgroundOnly is enabled/);
  assert.match(header, /Desktop turns auto-end after 120s/);
  assert.doesNotMatch(header, /Browser backgroundOnly is enabled/);

  const obuManual = buildObuInstructions(desktopCfg);
  assert.match(obuManual, /enabled automatically before CDP mouse or keyboard input/);
  assert.match(obuManual, /unless working in a dedicated agent browser/);
});
