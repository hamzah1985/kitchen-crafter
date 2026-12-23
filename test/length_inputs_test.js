'use strict';
const { test } = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const { chromium } = require('playwright');

test('native Length fields preserve exact values, parse fractions, reject invalid input and ignore stale replies', async () => {
  const browser = await chromium.launch({ channel: 'chrome', headless: true });
  try {
    const page = await browser.newPage();
    await page.setContent('<label>Width <input id="cW" type="number" value="23.62204724409449"><span class="u">in</span></label><button class="createbtn">Create</button><div id="rows"></div>');
    await page.evaluate(() => {
      window.requests = [];
      window.changed = [];
      window.created = 0;
      window.sketchup = { cm_lengths: (id, json) => window.requests.push({ id, entries: JSON.parse(json) }) };
      document.querySelector('#cW').addEventListener('change', e => window.changed.push(e.target.value));
      document.querySelector('button').addEventListener('click', () => window.created++);
    });
    await page.addScriptTag({ path: path.resolve(__dirname, '../kitchen_crafter/html/length_inputs.js') });
    await page.evaluate(() => KCSLengths.configure({ factor: 25.4, unit: 'in', decimals: 4, signature: [0, 1, 4] }));
    await page.waitForFunction(() => requests.length > 0);
    await page.evaluate(() => {
      const request = requests.shift();
      KCSLengths.receive(request.id, request.entries.map(e => ({ id: e.id, mm: e.mm, text: '~ 1\' 11 5/8"' })));
    });
    assert.equal(await page.locator('#cW').evaluate(e => e.value), '23.62204724409449');
    assert.equal(await page.locator('#cW').evaluate(e => Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').get.call(e)), '~ 1\' 11 5/8"');

    await page.locator('#cW').fill('2\' 6 1/2"');
    await page.locator('#cW').dispatchEvent('change');
    assert.deepEqual(await page.evaluate(() => changed), []);
    await page.locator('button').click();
    assert.equal(await page.evaluate(() => created), 0, 'a pending parse must block building with the old value');
    await page.evaluate(() => {
      const pending = requests.splice(0);
      const last = pending.pop();
      KCSLengths.receive(last.id, [{ id: '0', mm: 774.7, text: '2\' 6 1/2"' }]);
      pending.forEach(request => KCSLengths.receive(request.id, [{ id: '0', mm: 100, text: 'stale' }]));
    });
    assert.ok(Math.abs(Number(await page.locator('#cW').evaluate(e => e.value)) * 25.4 - 774.7) < 1e-9);
    assert.equal(await page.evaluate(() => changed.length), 1);
    await page.locator('button').click();
    assert.equal(await page.evaluate(() => created), 1);

    await page.locator('#cW').fill('nonsense');
    await page.locator('#cW').dispatchEvent('change');
    await page.evaluate(() => requests.splice(0).forEach(r => KCSLengths.receive(r.id, [{ id: '0', error: 'Invalid length' }])));
    await page.locator('button').click();
    assert.equal(await page.evaluate(() => created), 1);
    assert.equal(await page.locator('#cW').getAttribute('aria-invalid'), 'true');

    await page.evaluate(() => {
      document.querySelector('#cW').value = '24';
      document.querySelector('#rows').innerHTML = '<input class="row-h" type="number" value="12">';
    });
    await page.waitForFunction(() => document.querySelector('.row-h').type === 'text');
    assert.equal(await page.locator('#cW').getAttribute('aria-invalid'), null);
    await page.evaluate(() => KCSLengths.configure({ factor: 25.4, unit: 'in', decimals: 4, signature: [0, 3, 4] }));
    await page.waitForTimeout(35);
    assert.ok(await page.evaluate(() => requests.some(r => r.entries.some(e => e.mm === 609.5999999999999 || Math.abs(e.mm - 609.6) < 1e-8))));
  } finally { await browser.close(); }
});

test('whole-inch display units preserve Custom build dimensions and stock', async () => {
  const { startFixture } = require('./compact_ui_test');
  const fixture = await startFixture();
  const browser = await chromium.launch({ channel: 'chrome', headless: true });
  try {
    const page = await browser.newPage({ viewport: { width: 380, height: 724 } });
    await page.goto(fixture.url);
    await page.locator('#grid .card').first().waitFor();
    await page.locator('#workflowCustom').click();
    await page.evaluate(() => CM.setUnits(25.4, 'in', 0));
    await page.locator('#cCreate').click();
    const call = await page.evaluate(() => __bridgeCalls.find(entry => entry[0] === 'cm_build'));
    const spec = JSON.parse(call[1]);
    const options = JSON.parse(call[5]);
    assert.deepEqual([spec.width, spec.height, spec.depth], [600, 880, 619]);
    assert.deepEqual([options.panel_thickness, options.front_thickness, options.front_reveal], [18, 19, 2]);
  } finally {
    await browser.close();
    await new Promise(resolve => fixture.server.close(resolve));
  }
});

test('the production Custom editor sends a fractional width as exact millimetres', async () => {
  const { startFixture } = require('./compact_ui_test');
  const fixture = await startFixture();
  const browser = await chromium.launch({ channel: 'chrome', headless: true });
  try {
    const page = await browser.newPage({ viewport: { width: 340, height: 724 } });
    const errors = [];
    page.on('pageerror', error => errors.push(error.message));
    await page.goto(fixture.url);
    await page.locator('#grid .card').first().waitFor();
    await page.evaluate(() => {
      const recorded = window.sketchup;
      window.sketchup = new Proxy({}, { get(_object, name) {
        if (name !== 'cm_lengths') return recorded[name];
        return function (id, json) {
          const rows = JSON.parse(json).map(entry => {
            let mm = entry.mm;
            if (entry.text != null) mm = entry.text === '2\' 6 1/2"' ? 774.7 : Number(entry.text.replace(/"$/, '')) * 25.4;
            return Number.isFinite(mm) ? { id: entry.id, mm, text: String(mm / 25.4) + '"' } : { id: entry.id, error: 'Invalid length' };
          });
          setTimeout(() => KCSLengths.receive(id, rows), 5);
        };
      }});
      CM.setUnits(25.4, 'in', 4);
      KCSLengths.configure({ factor: 25.4, unit: 'in', decimals: 4, signature: [0, 1, 4] });
    });
    await page.locator('#workflowCustom').click();
    await page.locator('#cW').fill('2\' 6 1/2"');
    await page.locator('#cW').dispatchEvent('change');
    try {
      await page.waitForFunction(() => Math.abs(Number(document.querySelector('#cW').value) - 30.5) < 1e-9 && !document.querySelector('#cW').validationMessage, null, { timeout: 3000 });
    } catch (error) {
      const state = await page.locator('#cW').evaluate(e => ({ value: e.value, native: Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').get.call(e),
        type: e.type, state: e._kcsLength, message: e.validationMessage }));
      throw new Error(error.message + ' ' + JSON.stringify({ state, errors }));
    }
    await page.locator('#cCreate').click();
    try {
      await page.waitForFunction(() => __bridgeCalls.some(call => call[0] === 'cm_build'), null, { timeout: 3000 });
    } catch (error) {
      const state = await page.evaluate(() => ({ calls: __bridgeCalls.slice(-6),
        invalid: Array.from(document.querySelectorAll('.kcs-native-length')).filter(e => e.offsetParent !== null && (e._kcsLength.pending || e.validationMessage)).map(e => ({ id: e.id, value: e.value, message: e.validationMessage, pending: e._kcsLength.pending })),
        validation: document.querySelector('#builderValidation').textContent }));
      throw new Error(error.message + ' ' + JSON.stringify({ state, errors }));
    }
    const spec = await page.evaluate(() => JSON.parse(__bridgeCalls.filter(call => call[0] === 'cm_build').pop()[1]));
    assert.equal(spec.width, 774.7);
    assert.deepEqual(errors, []);
    assert.deepEqual(await page.evaluate(() => __observerLoops), []);
    assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
  } finally {
    await browser.close();
    await new Promise(resolve => fixture.server.close(resolve));
  }
});

test('unit and precision refreshes preserve an in-flight native parse and its committed millimetres',async()=>{
  const browser=await chromium.launch({channel:'chrome',headless:true});
  try{
    const page=await browser.newPage();
    await page.setContent('<input class="sets-width" type="number" value="300">');
    await page.evaluate(()=>{
      window.requests=[];window.changes=[];
      window.sketchup={cm_lengths:(id,json)=>requests.push({id,rows:JSON.parse(json)})};
      document.querySelector('input').addEventListener('change',e=>changes.push(e.target.value));
    });
    await page.addScriptTag({path:path.resolve(__dirname,'../kitchen_crafter/html/length_inputs.js')});
    await page.evaluate(()=>KCSLengths.configure({factor:1,unit:'mm',decimals:0,signature:[2,0,0]}));
    const input=page.locator('input');await input.fill('850 mm');await input.dispatchEvent('change');
    await page.evaluate(()=>{
      KCSLengths.rebase(document.querySelector('input'),1,10);
      KCSLengths.configure({factor:10,unit:'cm',decimals:1,signature:[3,0,1]});
      KCSLengths.configure({factor:10,unit:'cm',decimals:2,signature:[3,0,2]});
      const parse=requests.filter(r=>r.rows.some(e=>e.text!=null)).pop();
      KCSLengths.receive(parse.id,[{id:'0',mm:850,text:'85.00 cm'}]);
    });
    assert.equal(await input.evaluate(e=>e.value),'85');
    assert.equal(await input.evaluate(e=>e._kcsLength.pending),false);
    assert.equal(await input.evaluate(e=>e.validationMessage),'');
    assert.deepEqual(await page.evaluate(()=>changes),['85']);
    await page.evaluate(()=>{
      KCSLengths.rebase(document.querySelector('input'),10,1);
      KCSLengths.configure({factor:1,unit:'mm',decimals:0,signature:[2,0,0]});
    });
    assert.equal(await input.evaluate(e=>e.value),'850');
    assert.deepEqual(await page.evaluate(()=>changes),['85']);
  }finally{await browser.close();}
});

test('format refreshes leave invalid typed length text visible until the user corrects it',async()=>{
  const browser=await chromium.launch({channel:'chrome',headless:true});
  try{
    const page=await browser.newPage();
    await page.setContent('<input class="sets-width" type="number" value="300"><button>Other control</button>');
    await page.evaluate(()=>{
      window.sketchup={cm_lengths:(id,json)=>setTimeout(()=>KCSLengths.receive(id,JSON.parse(json).map(e=>
        e.text!=null?{id:e.id,error:'Invalid length'}:{id:e.id,mm:e.mm,text:String(e.mm/10)+' cm'})),1)};
    });
    await page.addScriptTag({path:path.resolve(__dirname,'../kitchen_crafter/html/length_inputs.js')});
    await page.evaluate(()=>KCSLengths.configure({factor:1,unit:'mm',decimals:0,signature:[2,0,0]}));
    const input=page.locator('input');await input.fill('not a length');await input.dispatchEvent('change');
    await page.waitForFunction(()=>document.querySelector('input').validationMessage==='Invalid length');
    await page.locator('button').click();
    await page.evaluate(()=>{
      KCSLengths.rebase(document.querySelector('input'),1,10);
      KCSLengths.configure({factor:10,unit:'cm',decimals:1,signature:[3,0,1]});
    });
    await page.waitForTimeout(60);
    assert.equal(await input.inputValue(),'not a length');
    assert.equal(await input.evaluate(e=>e.validationMessage),'Invalid length');
  }finally{await browser.close();}
});
