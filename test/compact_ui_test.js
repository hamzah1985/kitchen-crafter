// Real Chromium integration coverage for the compact production dialog.
// Requires Playwright (or NODE_PATH pointing at the bundled runtime packages).
// `node test/compact_ui_test.js --serve` opens a read-only local QA fixture:
// the real dialog receives Main.read_catalog through a recorded SketchUp bridge.
// No preset, model, installed plugin, or production HTML file is modified.
'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const http = require('node:http');
const os = require('node:os');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const ROOT = path.resolve(__dirname, '..');

function productionBootstrap() {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'kc-compact-catalog-'));
  try {
    return JSON.parse(execFileSync('ruby', ['-Itest/support', '-I.', '-rjson', '-'], {
      cwd: ROOT, encoding: 'utf8', env: Object.assign({}, process.env, {
        KCS_QA_DATA: directory, LOCALAPPDATA: directory, APPDATA: directory
      }),
      input: `require 'sketchup'
module Sketchup
  def self.find_support_file(_name); ENV.fetch('KCS_QA_DATA'); end
  def self.require(path); Kernel.require(path); end
  def self.add_observer(_observer); end
  def self.active_model; nil; end
end
module KitchenCrafter; module Main; @ui_built = true; end; end
require 'kitchen_crafter/main'
module KitchenCrafter::Main
  def self.user_presets; []; end
  def self.display_unit; [1.0, 'mm', 0]; end
end
puts JSON.generate({catalog: KitchenCrafter::Main.read_catalog,
  styles: KitchenCrafter::Main::STYLES,
  contract: KitchenCrafter::Main.context_menu_contract,
  kitchenSets: KitchenCrafter::KitchenSets.catalog})
`
    }));
  } finally {
    fs.rmSync(directory, { recursive: true, force: true });
  }
}

function fixtureScript(bootstrap) {
  return `<script>
window.__bridgeCalls = [];
window.__fixtureCatalog = ${JSON.stringify(bootstrap.catalog).replace(/</g, '\\u003c')};
window.__fixtureStyles = ${JSON.stringify(bootstrap.styles).replace(/</g, '\\u003c')};
window.__fixtureContract = ${JSON.stringify(bootstrap.contract).replace(/</g, '\\u003c')};
window.__fixtureKitchenSets = ${JSON.stringify(bootstrap.kitchenSets).replace(/</g, '\\u003c')};
window.sketchup = new Proxy({}, {get:function(_target, method) {
  return function() {
    var args = Array.prototype.slice.call(arguments);
    window.__bridgeCalls.push([method].concat(args));
    if (method === 'cm_plan_kitchen_set') {
      fetch('/qa-kitchen-set', {method:'POST',body:JSON.stringify(args)})
        .then(function(response){return response.json();})
        .then(function(result){if(result.error) CM.kitchenSetError(result.error,args[3]); else if(result.draft) CM.receiveKitchenSetFit(result.draft,result.recipe,args[3]); else CM.receiveKitchenSetRecipe(result.recipe,args[3]);});
    }
    if(method === 'cm_save_kitchen_set') {
      fetch('/qa-kitchen-set-save',{method:'POST',body:JSON.stringify(args)})
        .then(function(response){return response.json();})
        .then(function(result){if(result.error) CM.kitchenSetSaveError(result.error,args[1]); else CM.kitchenSetSaved(result.item,result.items,args[1]);});
    }
  };
}});
window.__observerLoops = [];
(function() {
  var NativeObserver = window.MutationObserver;
  window.MutationObserver = function(callback) {
    var turns = 0;
    var observer = new NativeObserver(function(records) {
      if (++turns > 200) {
        observer.disconnect();
        window.__observerLoops.push('MutationObserver exceeded 200 callbacks without returning to the event loop');
        return;
      }
      callback(records, observer);
    });
    window.setInterval(function() { turns = 0; }, 50);
    return observer;
  };
})();
<\/script>`;
}

async function startFixture() {
  const bootstrap = productionBootstrap(), catalog = bootstrap.catalog;
  const builtinSets=bootstrap.kitchenSets.slice();
  let savedSets=[];
  const server = http.createServer((req, res) => {
    const pathname = decodeURIComponent(new URL(req.url, 'http://127.0.0.1').pathname);
    const relative = pathname === '/' ? '/kitchen_crafter/html/dialog.html' : pathname;
    const filename = path.resolve(ROOT, '.' + relative);
    if (['/qa-kitchen-set','/qa-kitchen-set-save'].includes(pathname) && req.method === 'POST') {
      let body = '';
      req.on('data', chunk => { body += chunk; });
      req.on('end', () => {
        try {
          const args = JSON.parse(body);
          if(pathname === '/qa-kitchen-set-save') {
            const draft=JSON.parse(args[0]);
            if(draft.preset_id==='custom')draft.preset_id='user_set_'+Date.now()+'_'+savedSets.length;
            const code=`require 'json'
%w[layout_contract layout_recipe layout_openings planning_request layout_upper_planner layout_l_planner layout_planner kitchen_sets].each { |name| require "kitchen_crafter/#{name}" }
puts JSON.generate(KitchenCrafter::KitchenSets.custom_catalog_item(JSON.parse(STDIN.read)))`;
            const item=JSON.parse(execFileSync('ruby',['-I.','-e',code],{cwd:ROOT,encoding:'utf8',input:JSON.stringify(draft)}));
            savedSets=savedSets.filter(saved=>saved.id!==item.id).concat([item]);bootstrap.kitchenSets=builtinSets.concat(savedSets);
            res.writeHead(200,{'Content-Type':'application/json'});res.end(JSON.stringify({item,items:bootstrap.kitchenSets}));return;
          }
          const source = `require 'json'
%w[layout_contract layout_recipe layout_openings planning_request layout_upper_planner layout_l_planner layout_planner kitchen_sets].each { |name| require "kitchen_crafter/#{name}" }
args = JSON.parse(STDIN.read)
begin
  settings = {'style_id' => args[1], 'builder_options' => JSON.parse(args[2])}
  draft = args[4] && !args[4].empty? ? KitchenCrafter::KitchenSets.fit_to_lengths(args[0], JSON.parse(args[4])) : JSON.parse(args[0])
  result = {'recipe' => KitchenCrafter::KitchenSets.recipe(draft, settings)}
  result['draft'] = draft if args[4] && !args[4].empty?
  puts JSON.generate(result)
rescue StandardError => e
  puts JSON.generate('error' => e.message)
end`;
          const output = execFileSync('ruby', ['-I.', '-e', source], {cwd:ROOT,encoding:'utf8',input:JSON.stringify(args)});
          res.writeHead(200, {'Content-Type':'application/json'}); res.end(output);
        } catch (error) {
          res.writeHead(500, {'Content-Type':'application/json'}); res.end(JSON.stringify({error:error.message}));
        }
      });
      return;
    }
    if (!filename.startsWith(ROOT + path.sep)) { res.writeHead(403); return res.end(); }
    if (pathname === '/qa-catalog.json') {
      res.writeHead(200, { 'Content-Type': 'application/json' });
      return res.end(JSON.stringify(catalog));
    }
    try {
      let content = fs.readFileSync(filename);
      const extension = path.extname(filename);
      const mime = { '.html':'text/html', '.js':'text/javascript', '.css':'text/css', '.png':'image/png', '.svg':'image/svg+xml', '.json':'application/json' }[extension] || 'application/octet-stream';
      if (relative === '/kitchen_crafter/html/dialog.html') {
        content = content.toString('utf8').replace('<head>', '<head>' + fixtureScript(bootstrap));
        content = content.replace('</body>', '<script>window.CM.setStyles(window.__fixtureStyles);window.CM.setContextMenuContract(window.__fixtureContract);window.CM.setUnits(1,"mm",0);window.CM.load(window.__fixtureCatalog);window.CM.loadKitchenSets(window.__fixtureKitchenSets);<\/script></body>');
      }
      res.writeHead(200, { 'Content-Type': mime, 'Cache-Control': 'no-store' });
      res.end(content);
    } catch (error) {
      res.writeHead(error.code === 'ENOENT' ? 404 : 500);
      res.end(error.message);
    }
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  return { catalog, server, url: 'http://127.0.0.1:' + server.address().port + '/kitchen_crafter/html/dialog.html' };
}

if (process.argv.includes('--serve')) {
  startFixture().then(fixture => {
    console.log('Production dialog with ' + fixture.catalog.length + ' real built-in presets: ' + fixture.url);
    console.log('The local QA bridge records callbacks; it does not create SketchUp geometry.');
  }).catch(error => { console.error(error); process.exitCode = 1; });
} else if (require.main === module) {
  const { test, before, after } = require('node:test');
  const { chromium } = require('playwright');
  let fixture, browser;
  before(async () => {
    fixture = await startFixture();
    browser = await chromium.launch({ channel: 'chrome', headless: true });
  });
  after(async () => {
    if (browser) await browser.close();
    if (fixture) await new Promise(resolve => fixture.server.close(resolve));
  });

  async function dialog(t, initScript) {
    const context = await browser.newContext({ viewport: { width: 380, height: 724 } });
    const page = await context.newPage();
    if (initScript) await context.addInitScript(initScript);
    page.setDefaultTimeout(5000);
    const errors = [];
    page.on('pageerror', error => errors.push(error.message));
    t.after(async () => {
      const loops = await page.evaluate(() => window.__observerLoops);
      await context.close();
      assert.deepEqual(errors, [], 'production scripts must not throw');
      assert.deepEqual(loops, [], 'DOM observers must settle without starving the event loop');
    });
    await page.goto(fixture.url);
    await page.waitForSelector('#grid .card');
    return page;
  }

  async function setViewer(page, open) {
    const pane = page.locator('#viewpane');
    const current = await pane.evaluate(node => node.classList.contains('on'));
    if (current !== open) {
      await page.locator('#pane-toggle-btn').click();
      await page.waitForFunction(expected =>
        document.getElementById('viewpane').classList.contains('on') === expected, open);
    }
  }

  test('production catalog loads without observer loops and its footer delegates the selected Place action', async t => {
    const page = await dialog(t);
    assert.ok(fixture.catalog.length > 50, 'use the actual Ruby preset inventory');
    const card = page.locator('#grid .card').nth(1);
    await card.locator('.thumb').click();
    await page.waitForFunction(() => !document.getElementById('kcCompactFooter').hidden);
    const name = await page.locator('#grid .card.selected .name').textContent();
    await page.waitForFunction(name => document.getElementById('kcFooterCardName').textContent === name, name);
    assert.equal(await page.locator('#kcFooterCardName').textContent(), name);
    assert.equal(await page.locator('#kcFooterFinish').textContent(), await page.locator('#finishName').textContent());
    await page.locator('#kcFooterPlace').click();
    const calls = await page.evaluate(() => window.__bridgeCalls.filter(call => call[0] === 'cm_place'));
    assert.equal(calls.length, 1, 'the footer must call the real placement bridge once');
    assert.ok(calls[0].slice(1).some(value => typeof value === 'string' && value.includes(fixture.catalog[1].file)), 'placement must use the selected real preset');
    await page.waitForTimeout(80);
  });

  test('catalog offers missing-thumbnail generation below the whole-kitchen prompt', async t => {
    const page = await dialog(t);
    const prompt = page.locator('#thumbnailPrompt');
    assert.equal(await prompt.isVisible(), true);
    assert.equal(await prompt.locator('h2').textContent(), 'Generate missing thumbnails');
    assert.equal(await prompt.evaluate(node => node.parentElement.id), 'kcCatalogPage');
    assert.equal(await page.evaluate(() => {
      const catalog = document.getElementById('kcCatalogPage');
      return Array.prototype.indexOf.call(catalog.children, document.getElementById('thumbnailPrompt')) >
        Array.prototype.indexOf.call(catalog.children, document.getElementById('kitchenStart'));
    }), true, 'the thumbnail indication must sit below whole-kitchen line planning');
    await prompt.click();
    const calls = await page.evaluate(() => window.__bridgeCalls.filter(call => call[0] === 'cm_generate_missing_thumbnails'));
    assert.equal(calls.length, 1, 'the catalog indication must call missing-only thumbnail generation');
  });

  test('catalog exposes the plinth control beside Saved presets', async t => {
    const page = await dialog(t);
    const baseButton = page.locator('#kcCatalogBase');
    assert.equal(await baseButton.getAttribute('aria-label'), 'Plinth & feet');
    assert.equal(await baseButton.evaluate(node => node.parentElement.id), 'catalogTools');
    await baseButton.click();
    assert.equal(await page.locator('#kcSubpage').isVisible(), true);
    assert.equal(await page.locator('.kc-subhead h2').textContent(), 'Base & plinth');
    assert.equal(await page.locator('#optBase').isVisible(), true);
    assert.deepEqual(await page.locator('#optBase option').allTextContents(),
      ['Recessed plinth', 'Built-in kick', 'Metal base', 'Island base']);
    await page.locator('#optBase').selectOption('legs');
    assert.equal(await page.locator('#optBase').inputValue(), 'legs');
    await page.locator('#kcSubpageDone').click();
    assert.equal(await page.locator('#kcSubpage').isVisible(), false);
  });

  test('compact catalog keeps the original cabinet thumbnails', async t => {
    const page = await dialog(t);
    const gridColumns = await page.locator('#grid').evaluate(node =>
      getComputedStyle(node).gridTemplateColumns.trim().split(/\s+/).length);
    assert.equal(gridColumns, 3,
      'compact catalog should use three cabinet cards per row');
    assert.equal(await page.locator('.kc-windowbar').evaluate(node =>
      getComputedStyle(node).display), 'none',
      'compact UI must not draw a second title bar inside HtmlDialog');
    const first = page.locator('#grid .card').first();
    const thumbBox = await first.locator('.thumb').boundingBox();
    assert.ok(thumbBox && Math.abs(thumbBox.width - thumbBox.height) < 1.5,
      'compact catalog thumbnail slots should stay square');
    const thumbnail = first.locator('.thumb img');
    await thumbnail.waitFor();
    assert.match(await thumbnail.getAttribute('src'), /base_200_1drawer__scandi\.png$/,
      'catalog cards should use the shipped cabinet thumbnail asset');
    assert.equal(await thumbnail.evaluate(image => image.naturalWidth > 0), true,
      'the shipped cabinet thumbnail should load instead of falling back to SVG artwork');
    await first.locator('.thumb').click();
    assert.equal(await page.locator('#toast').isHidden(), true,
      'selecting a cabinet should not show a transient preview toast');
    assert.equal(await first.locator('.thumb').evaluate(node => getComputedStyle(node).outlineStyle), 'none',
      'selecting a cabinet should not paint a focus outline inside its card border');
  });

  test('footer Edit loads selected catalog dimensions into the real Custom editor', async t => {
    const page = await dialog(t);
    await page.locator('#grid .card').nth(1).locator('.thumb').click();
    await page.locator('#kcFooterEdit').click();
    assert.equal(await page.locator('#app-column').getAttribute('data-workflow'), 'custom');
    assert.equal(await page.locator('#cW').inputValue(), String(fixture.catalog[1].wmm));
  });

  test('viewer opens by default, expands in place, and preserves its state while Plan hides it', async t => {
    const page = await dialog(t);
    const pane = page.locator('#viewpane');
    await page.waitForFunction(() => document.getElementById('viewpane').classList.contains('on'));
    assert.equal(await pane.evaluate(node => node.classList.contains('on')), true,
      'the compact dialog must open the viewer by default');
    await setViewer(page, false);
    await page.reload();
    await page.waitForSelector('#grid .card');
    await page.waitForFunction(() => document.getElementById('viewpane').classList.contains('on'));
    assert.equal(await pane.evaluate(node => node.classList.contains('on')), true,
      'the viewer must open by default on subsequent compact dialog launches');
    await page.locator('#workflowCustom').click();
    assert.equal(await pane.evaluate(node => node.classList.contains('on')), true,
      'changing workflow must preserve the open viewer');
    await page.locator('#workflowCatalog').click();
    await page.locator('#pane-toggle-btn').click();
    await page.waitForFunction(() => !document.getElementById('viewpane').classList.contains('on'));
    assert.equal(await pane.evaluate(node => node.classList.contains('on')), false,
      'the toggle must close the default-open viewer');
    await page.locator('#workflowCustom').click();
    assert.equal(await pane.evaluate(node => node.classList.contains('on')), false,
      'manual closing must remain collapsed across viewer workflows');
    await page.locator('#workflowCatalog').click();
    await page.locator('#pane-toggle-btn').click();
    await page.waitForFunction(() => document.getElementById('viewpane').classList.contains('on'));
    const normal = (await pane.boundingBox()).height;
    await page.locator('#kcViewerExpand').click();
    assert.ok((await pane.boundingBox()).height > normal + 100, 'Expand must enlarge the inline viewport');
    assert.equal(await page.evaluate(() => window.innerWidth), 380);
    await page.locator('#pane-toggle-btn').click();
    await page.waitForFunction(() => !document.getElementById('viewpane').classList.contains('kc-viewer-expanded'));
    assert.equal(await page.locator('#kcViewerExpand').getAttribute('aria-pressed'), 'false');

    await setViewer(page, true);
    const returnWorkflows = ['workflowCatalog', 'workflowCustom', 'workflowIsland'];
    for (let index = 0; index < returnWorkflows.length; index += 1) {
      const returnWorkflow = returnWorkflows[index];
      await page.locator('#workflowSettings').click();
      assert.equal(await pane.isVisible(), false, 'Plan must hide the embedded viewer');
      assert.equal(await pane.evaluate(node => node.classList.contains('on')), true,
        'Plan must preserve an open viewer while it is hidden');
      if (index === 0) {
        await page.evaluate(data => window.CM.setSelectedLineData(data), {
          display_label: 'linear', topology: {}, tolerances: {},
          runs: [{ id: 'A', clear_length_mm: 3600, origin_mm: [0, 0],
            direction: [1, 0], room_facing_normal: [0, -1], room_facing_normal_status: 'inferred' }]
        });
        await page.waitForFunction(() => !document.getElementById('kcPlanPrimary').disabled);
        await page.locator('#kcPlanPrimary').click();
      }
      await page.locator('#' + returnWorkflow).click();
      assert.equal(await pane.isVisible(), true);
      assert.equal(await pane.evaluate(node => node.classList.contains('on')), true,
        'returning from Plan must restore the open viewer');
    }

    await setViewer(page, false);
    await page.locator('#workflowSettings').click();
    assert.equal(await pane.isVisible(), false);
    await page.locator('#workflowCatalog').click();
    assert.equal(await pane.isVisible(), true);
    assert.equal(await pane.evaluate(node => node.classList.contains('on')), false,
      'Plan must also preserve a viewer that the user closed manually');
  });

  test('startup viewer remains pending when Plan owns the shell before the timer fires', async t => {
    const page = await dialog(t, () => {
      window.__heldInitialPaneTimers = [];
      const nativeSetTimeout = window.setTimeout;
      window.setTimeout = function (fn, ms) {
        if (ms === 900) {
          window.__heldInitialPaneTimers.push(fn);
          return 9001;
        }
        return nativeSetTimeout(fn, ms);
      };
    });
    await page.waitForSelector('#workflowSettings');
    await page.locator('#workflowSettings').click();
    await page.evaluate(() => window.__heldInitialPaneTimers.forEach(fn => fn()));
    assert.equal(await page.locator('#viewpane').evaluate(node => node.classList.contains('on')), false);
    await page.locator('#workflowCatalog').click();
    await page.waitForFunction(() => document.getElementById('viewpane').classList.contains('on'));
  });

  test('an early explicit viewer toggle cancels the delayed startup open', async t => {
    const page = await dialog(t, () => {
      window.__heldInitialPaneTimers = [];
      const nativeSetTimeout = window.setTimeout;
      window.setTimeout = function (fn, ms) {
        if (ms === 900) {
          window.__heldInitialPaneTimers.push(fn);
          return 9002;
        }
        return nativeSetTimeout(fn, ms);
      };
    });
    const pane = page.locator('#viewpane');
    await page.locator('#pane-toggle-btn').click();
    await page.waitForFunction(() => document.getElementById('viewpane').classList.contains('on'));
    await page.locator('#pane-toggle-btn').click();
    await page.waitForFunction(() => !document.getElementById('viewpane').classList.contains('on'));
    await page.evaluate(() => window.__heldInitialPaneTimers.forEach(fn => fn()));
    assert.equal(await pane.evaluate(node => node.classList.contains('on')), false);
    await page.locator('#workflowSettings').click();
    await page.locator('#workflowCatalog').click();
    assert.equal(await pane.evaluate(node => node.classList.contains('on')), false,
      'the explicit early close must remain closed after a workflow round trip');
  });

  test('Preferences preserves the active workflow and appliance/theme settings across a dialog reload', async t => {
    const page = await dialog(t);
    await page.locator('#kcPreferencesBtn').click();
    assert.equal(await page.locator('#app-column').getAttribute('data-workflow'), 'catalog', 'preferences must open within the current workflow');
    await page.locator('#kcDefaultAppliances').uncheck();
    await page.locator('#kcSaveDefaults').click();
    await page.locator('#themePreference').selectOption('dark');
    assert.equal(await page.locator('html').getAttribute('data-theme'), 'dark');
    await page.reload();
    await page.locator('#kcPreferencesBtn').click();
    assert.equal(await page.locator('#kcDefaultAppliances').isChecked(), false);
    assert.equal(await page.locator('#themePreference').inputValue(), 'dark');
    const backgrounds = await page.evaluate(() => ['.workflow-tabs-wrap', '#settingsPanel'].map(selector => {
      let node = document.querySelector(selector);
      while (node) {
        const color = getComputedStyle(node).backgroundColor;
        if (color !== 'rgba(0, 0, 0, 0)' && color !== 'transparent') return color;
        node = node.parentElement;
      }
      return 'rgb(255, 255, 255)';
    }));
    backgrounds.forEach(color => {
      const rgb = color.match(/[\d.]+/g).slice(0, 3).map(Number);
      assert.ok(rgb.every(component => component < 100), 'dark mode must cover the entire compact shell: ' + color);
    });
  });

  test('the header is one row that keeps every tab and action at the narrowest width', async t => {
    const page = await dialog(t);
    assert.equal(await page.locator('.title-row').count(), 0,
      'the reclaimed title row must not come back');
    assert.equal(await page.locator('#kcCollapseBtn').count(), 0);
    await page.setViewportSize({ width: 340, height: 724 });
    const row = await page.locator('.workflow-tabs-wrap').boundingBox();
    assert.ok(Math.abs(row.height - 42) <= 1,
      'the header must stay a single 42px row: ' + row.height);
    const offsets = await page.evaluate(() => {
      const band = document.querySelector('.workflow-tabs-wrap').getBoundingClientRect();
      const centre = node => {
        const box = node.getBoundingClientRect();
        return (box.top + box.height / 2) - (band.top + band.height / 2);
      };
      return Array.from(document.querySelectorAll('.workflow-tab span'), centre)
        .concat(centre(document.querySelector('.kc-topbar-actions')));
    });
    assert.ok(offsets.every(offset => Math.abs(offset) <= 1),
      'tab labels and panel actions must sit on the row centre: ' + offsets.join(', '));
    const clipped = await page.evaluate(() => Array.from(
      document.querySelectorAll('.workflow-tabs .workflow-tab'),
      node => node.scrollWidth - node.clientWidth
    ).some(overflow => overflow > 1));
    assert.equal(clipped, false, 'the shortened tab labels must fit the narrowest dialog');
    const actions = await page.locator('.kc-topbar-actions').boundingBox();
    assert.ok(actions.width > 0, 'Preferences and More must stay visible in the tab row');
    assert.ok(actions.x >= row.x && actions.x + actions.width <= row.x + row.width + 1,
      'the panel actions must stay inside the tab row');
    assert.equal(await page.locator('#kcPreferencesBtn').isVisible(), true);
    assert.equal(await page.locator('#kcMoreBtn').isVisible(), true);
  });

  test('appliance and detail preferences reach real placement and survive editing a saved design', async t => {
    const page = await dialog(t);
    await page.locator('#kcPreferencesBtn').click();
    await page.locator('#kcDefaultAppliances').uncheck();
    await page.locator('#kcSaveDefaults').click();
    await page.locator('#kcDefaultInteriors').check();
    await page.locator('#kcSaveDefaults').click();
    await page.locator('#workflowCatalog').click();
    await page.locator('#grid .card').first().locator('.thumb').click();
    await page.locator('#kcFooterPlace').click();
    const options = await page.evaluate(() => {
      const call = window.__bridgeCalls.filter(entry => entry[0] === 'cm_place').pop();
      return call && JSON.parse(call[6]);
    });
    assert.ok(options, 'catalog placement must reach the native callback');
    assert.equal(options.show_appliance_models, false);
    assert.equal(options.hide_interior, false);

    await page.evaluate(() => {
      const preset = Object.assign({}, window.__fixtureCatalog.find(card => card.front === 'door'), {
        name: 'QA retained preferences', file: 'qa_retained_preferences', user: true,
        opts: { show_appliance_models: true, hide_interior: true }
      });
      window.CM.load([preset]);
    });
    await page.locator('#grid .card .thumb').click();
    await page.locator('#kcFooterEdit').click();
    await page.locator('#kcPreferencesBtn').click();
    assert.equal(await page.locator('#kcDefaultAppliances').isChecked(), false,
      'a saved item must not overwrite the app-wide appliance preference');
    assert.equal(await page.locator('#kcDefaultInteriors').isChecked(), true,
      'a saved item must not overwrite the app-wide detail preference');
  });

  test('all five workflows fit the narrow supported panel without horizontal overflow', async t => {
    const page = await dialog(t);
    for (const width of [340, 380, 430]) {
      await page.setViewportSize({ width, height: 724 });
      for (const id of ['workflowCatalog', 'workflowSets', 'workflowCustom', 'workflowIsland', 'workflowSettings']) {
        await page.locator('#' + id).click();
        const overflow = await page.evaluate(() => ({
          document: document.documentElement.scrollWidth - window.innerWidth,
          column: document.getElementById('app-column').scrollWidth - window.innerWidth
        }));
        assert.ok(overflow.document <= 1 && overflow.column <= 1,
          id + ' overflows the ' + width + 'px dialog: ' + JSON.stringify(overflow));
      }
    }
  });

  test('the shared header matches the approved mockup sizing', async t => {
    const page = await dialog(t);
    const reference = await page.context().newPage();
    await reference.setViewportSize({ width: 1000, height: 950 });
    await reference.goto(fixture.url.replace('/kitchen_crafter/html/dialog.html', '/mockups/compact-ui.html'));
    assert.equal(await page.locator('.kc-windowbar').evaluate(node =>
      getComputedStyle(node).display), 'none',
      'the native HtmlDialog title bar replaces the mockup window bar');
    const pairs = [
      ['.workflow-tabs-wrap', '.tabs']
    ];
    for (const [actualSelector, expectedSelector] of pairs) {
      const actualHeight = (await page.locator(actualSelector).boundingBox()).height;
      const expectedHeight = (await reference.locator(expectedSelector).boundingBox()).height;
      assert.ok(Math.abs(actualHeight - expectedHeight) <= 1,
        actualSelector + ' must use the mockup height: ' + actualHeight + ' versus ' + expectedHeight);
    }
    const referenceCard = reference.locator('.cab-card').first();
    await referenceCard.focus();
    assert.equal(await referenceCard.evaluate(node => getComputedStyle(node).outlineStyle), 'none',
      'the mockup cabinet card should not add an inner focus outline');
  });

  test('compact width filtering uses native units and preserves the selected cabinet across a refresh', async t => {
    const page = await dialog(t);
    const selected = await page.locator('#grid .card.selected').getAttribute('aria-label');
    await page.locator('#kcCatalogFilters').click();
    await page.locator('#kcExactWidth').fill('600');
    await page.locator('#kcExactWidth').press('Tab');
    await page.locator('#kcSubpageDone').click();
    assert.equal(await page.locator('#grid .card.selected').getAttribute('aria-label'), selected);
    const widths = await page.locator('#grid .card .dims').allTextContents();
    assert.ok(widths.length > 0 && widths.every(text => /^W 600\b/.test(text)));
    assert.equal(await page.locator('#kcFooterPlace').isEnabled(), true);
    await page.evaluate(() => window.CM.setUnits(10, 'cm', 1));
    await page.locator('#kcCatalogFilters').click();
    assert.equal(await page.locator('#kcExactWidth').inputValue(), '60', '600mm remains60cm after the native unit update');
    await page.locator('#kcExactWidth').fill('');
    await page.locator('#kcExactWidth').press('Tab');
    await page.locator('#kcSubpageDone').click();
    assert.ok(await page.locator('#grid .card').count() > widths.length);
  });

  test('compact front choices drive the real Custom controls and individual row editor', async t => {
    const page = await dialog(t);
    await page.locator('#workflowCustom').click();
    await page.locator('#kcCustomFrontDetails summary').click();
    await page.locator('[data-compact-front="double"]').click();
    assert.equal(await page.locator('#cFront').inputValue(), 'door');
    assert.equal(await page.locator('#optDoors').inputValue(), 'double');
    await page.locator('[data-compact-front="mixed"]').click();
    assert.equal(await page.locator('#cFront').inputValue(), 'custom');
    await page.locator('.kc-builder-sections-link').click();
    assert.equal(await page.locator('#rowEditor').isVisible(), true);
    assert.equal(await page.locator('#kcSubpage [data-kc-page]').getAttribute('data-kc-page'), 'sections');
    const firstRow = page.locator('#rowList .row-item').first();
    assert.equal(await firstRow.locator('.kc-builder-section-main > .row-lock').count(), 1,
      'the section lock should sit beside its number in the always-visible row controls');
    assert.equal(await firstRow.locator('.kc-builder-section-extras .row-lock').count(), 0,
      'the section lock should not move into the collapsible row details');
    assert.equal(await firstRow.locator('.kc-builder-section-main > .row-lock').isVisible(), true);
    assert.equal(await firstRow.locator('.kc-builder-section-extras').getAttribute('hidden') !== null, true,
      'row details should remain collapsible independently of the lock control');
  });

  test('compact island Undo restores native modules and pendant lamps reach the real recipe', async t => {
    const page = await dialog(t);
    await page.locator('#workflowIsland').click();
    const count = await page.locator('#islandModuleList .island-module').count();
    await page.locator('#islandAddModule').click();
    assert.equal(await page.locator('#islandModuleList .island-module').count(), count + 1);
    await page.locator('#kcIslandUndo').click();
    assert.equal(await page.locator('#islandModuleList .island-module').count(), count);
    await page.locator('#islandBuilder summary').filter({ hasText: 'Lighting' }).click();
    await page.locator('#kcIslandLamps').check();
    assert.equal(await page.evaluate(() => window.CM.compactIslandLampsState()), true);
    assert.equal(await page.evaluate(() => window.CM.compactCaptureIslandDraft().state.lamps), true);
  });

  test('Appearance keeps opening controls in Interiors and applies through the existing native action', async t => {
    const page = await dialog(t);
    await page.evaluate(() => window.CM.setSelectionAvailable(2));
    await page.locator('#kcMoreBtn').click();
    await page.locator('.kc-compact-menu [data-action="finish"]').click();
    assert.equal(await page.locator('#openAmt').isVisible(), false);
    assert.equal(await page.locator('#openAmt').isDisabled(), true);
    await page.locator('#fsQuick button').first().click();
    const selectedColor = await page.locator('#finishPick').inputValue();
    await page.locator('#recolorBtn').click();
    const calls = await page.evaluate(() => window.__bridgeCalls.filter(call => call[0] === 'cm_update_settings'));
    assert.equal(calls.length, 1);
    assert.equal(calls[0][1], 'color');
    assert.equal(calls[0][2].toLowerCase(), selectedColor.toLowerCase());
    assert.equal(JSON.parse(calls[0][3]).hide_interior, true);
    await page.locator('#kcSubpageDone').click();
    // Native/viewer entry points retain this original hidden trigger. Exercise
    // its production listener as well as the visible compact menu adapter.
    await page.evaluate(() => document.getElementById('toggleFinish').click());
    assert.equal(await page.locator('#kcSubpage [data-kc-page]').getAttribute('data-kc-page'), 'finish');
  });

  test('Notes retains the original controls and saves the exact entered metadata', async t => {
    const page = await dialog(t);
    await page.evaluate(() => window.CM.setSelectionAvailable(1));
    await page.locator('#kcMoreBtn').click();
    await page.locator('.kc-compact-menu [data-action="notes"]').click();
    await page.locator('#noteUrl').fill('https://example.com/cabinet-spec');
    await page.locator('#noteText').fill('Confirm the handle spacing before installation.');
    await page.locator('#noteSave').click();
    const calls = await page.evaluate(() => window.__bridgeCalls.filter(call => call[0] === 'cm_save_notes'));
    assert.equal(calls.length, 1);
    assert.equal(calls[0][1], 'https://example.com/cabinet-spec');
    assert.equal(calls[0][2], 'Confirm the handle spacing before installation.');
  });

  test('returning from Custom or Island restores the selected Catalog preview rather than the previous workflow', async t => {
    const page = await dialog(t);
    await page.locator('#grid .card').nth(1).locator('.thumb').click();
    const width = fixture.catalog[1].wmm;
    await setViewer(page, true);
    await page.waitForTimeout(260);
    await page.locator('#workflowCustom').click();
    await page.locator('#cW').fill('850');
    await page.locator('#cW').press('Tab');
    await page.waitForTimeout(260);
    for (const workflow of ['workflowCustom', 'workflowIsland']) {
      await page.locator('#' + workflow).click();
      await page.waitForTimeout(260);
      await page.locator('#workflowCatalog').click();
      await page.waitForTimeout(260);
      const spec = await page.evaluate(() => JSON.parse(window.__bridgeCalls.filter(call => call[0] === 'cm_preview_mesh').pop()[1]));
      assert.equal(spec.category, fixture.catalog[1].build_category);
      assert.equal(spec.width, width);
      assert.equal(spec.front, fixture.catalog[1].front);
    }
  });

  test('closing or switching to Plan cancels queued meshes and rejects late preview errors', async t => {
    const page = await dialog(t);
    for (const closeId of ['pane-toggle-btn', 'workflowSettings']) {
      await page.locator('#workflowCatalog').click();
      await page.evaluate(id => {
        window.__bridgeCalls.length = 0;
        if (id === 'workflowSettings') document.getElementById(id).click();
      }, closeId);
      if (closeId === 'pane-toggle-btn') await setViewer(page, false);
      await page.waitForTimeout(300);
      assert.equal(await page.evaluate(() => window.__bridgeCalls.filter(call => call[0] === 'cm_preview_mesh').length), 0);
    }
    await page.locator('#workflowCatalog').click();
    await setViewer(page, true);
    await page.waitForTimeout(260);
    const generation = await page.evaluate(() => window.__bridgeCalls.filter(call => call[0] === 'cm_preview_mesh').pop()[6]);
    await setViewer(page, false);
    await page.evaluate(id => window.previewMeshError('Outdated cabinet failure', id), generation);
    assert.equal(await page.locator('#viewpane .viewhint').textContent().then(text => text.includes('Outdated cabinet failure')), false);
  });

  test('saved catalog previews use saved appearance and current app-wide model preferences', async t => {
    const page = await dialog(t);
    await page.locator('#kcPreferencesBtn').click();
    await page.locator('#kcDefaultAppliances').uncheck();
    await page.locator('#kcSaveDefaults').click();
    await page.locator('#kcSubpageDone').click();
    await page.evaluate(() => {
      const saved = Object.assign({}, window.__fixtureCatalog[1], {
        user: true, file: 'qa_saved_shaker', name: 'Saved Shaker',
        style: 'shaker', ftype: 'color', fvalue: '#123456',
        opts: { panel_thickness: 19, hide_interior: false, show_appliance_models: true, open: 75 }
      });
      window.CM.load([saved]);
      window.CM.load([Object.assign({}, saved)]);
    });
    await setViewer(page, true);
    await page.waitForTimeout(260);
    const call = await page.evaluate(() => window.__bridgeCalls.filter(entry => entry[0] === 'cm_preview_mesh').pop());
    assert.equal(call[2], 'shaker');
    assert.equal(call[3], 'color');
    assert.equal(call[4], '#123456');
    const options = JSON.parse(call[5]);
    assert.equal(options.panel_thickness, 19);
    assert.equal(options.show_appliance_models, false);
    assert.equal(options.hide_interior, true);
    assert.equal(options.open, 0);
    assert.equal(await page.locator('#stylePick').inputValue(), 'scandi', 'preview must not overwrite live style controls');
    await page.locator('#kcFooterPlace').click();
    const placed = await page.evaluate(() => JSON.parse(window.__bridgeCalls.filter(entry => entry[0] === 'cm_place').pop()[6]));
    assert.equal(placed.show_appliance_models, false);
    assert.equal(placed.hide_interior, true);
  });

  test('Corner is a display category while placement retains each real cabinet build category', async t => {
    const page = await dialog(t);
    await page.locator('#categories [data-cat="Corner"]').click();
    const corners = fixture.catalog.filter(card => card.front === 'blind' || card.category === 'Corner');
    assert.equal(await page.locator('#grid .card').count(), corners.length);
    await page.locator('#grid .card').last().locator('.thumb').click();
    await setViewer(page, true);
    await page.waitForTimeout(260);
    const spec = await page.evaluate(() => JSON.parse(window.__bridgeCalls.filter(call => call[0] === 'cm_preview_mesh').pop()[1]));
    assert.equal(spec.category, corners[corners.length - 1].build_category);
    assert.equal(spec.wall, corners[corners.length - 1].wall);
    await page.locator('#kcFooterPlace').click();
    const place = await page.evaluate(() => window.__bridgeCalls.filter(call => call[0] === 'cm_place').pop());
    assert.equal(place[2], corners[corners.length - 1].file);
  });
}

module.exports = { productionCatalog: () => productionBootstrap().catalog, startFixture };

