// Drives a running web app in headless Chromium and saves one screenshot per screen, with the place of every
// button, link, input and heading on it, for build.mjs.
// Usage: node capture.mjs <plan.json> <out-dir>   (Chromium on PATH, or CHROMIUM=/path/to/chromium)
// The plan: see "Capture plan" in ../SKILL.md.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn, execFileSync } from 'node:child_process';

const [, , planFile, outDir] = process.argv;
if (!planFile || !outDir) { console.error('usage: node capture.mjs <plan.json> <out-dir>'); process.exit(2); }
const plan = JSON.parse(fs.readFileSync(planFile, 'utf8'));
const vp = { width: 390, height: 844, scale: 2, mobile: true, ...plan.viewport };
fs.mkdirSync(outDir, { recursive: true });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const J = JSON.stringify;

const port = 9300 + Math.floor(Math.random() * 600);
const profile = fs.mkdtempSync(path.join(process.env.TMPDIR || os.tmpdir(), 'flow-map-chrome-'));
const chrome = spawn(process.env.CHROMIUM || 'chromium', ['--headless=new', '--no-sandbox', '--remote-debugging-port=' + port,
  '--user-data-dir=' + profile, '--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream', 'about:blank'], { stdio: 'ignore' });
const stop = async () => {
  const exited = new Promise((r) => chrome.once('exit', r));
  chrome.kill();
  await Promise.race([exited, sleep(3000)]);
  try { fs.rmSync(profile, { recursive: true, force: true, maxRetries: 5 }); } catch {}
};

let list;
for (let i = 0; i < 60 && !list; i++) { try { list = await (await fetch('http://127.0.0.1:' + port + '/json/list')).json(); } catch { await sleep(500); } }
if (!list) { await stop(); throw new Error('Chromium did not start'); }
const ws = new WebSocket(list.find((t) => t.type === 'page').webSocketDebuggerUrl);
await new Promise((r) => (ws.onopen = r));
let id = 0; const pending = new Map();
const send = (method, params = {}) => new Promise((r) => { const i = ++id; pending.set(i, r); ws.send(J({ id: i, method, params })); });
const ev = async (expression) => {
  const r = await send('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true });
  if (r.result?.exceptionDetails) console.log('eval error:', J(r.result.exceptionDetails).slice(0, 300));
  return r.result?.result?.value;
};

// Chromium does not use the HTTP proxy of the environment. Requests to plan.proxyHosts (URL patterns such as
// "https://*.example.com/*", for fonts and icons on a CDN) are fetched with curl, which does, and handed back.
const cache = new Map();
const mime = (p) => ({ woff2: 'font/woff2', woff: 'font/woff', svg: 'image/svg+xml', css: 'text/css', js: 'text/javascript', png: 'image/png' })[p.split('.').pop()] || 'application/octet-stream';
let cdnFailed = 0;
ws.onmessage = (m) => {
  const d = JSON.parse(m.data);
  if (d.method === 'Fetch.requestPaused') {
    const { requestId, request } = d.params;
    let body = cache.get(request.url);
    if (!body) {
      try { body = execFileSync('curl', ['-sSfL', '--max-time', '20', request.url]); cache.set(request.url, body); }
      catch { cdnFailed++; send('Fetch.failRequest', { requestId, errorReason: 'Failed' }); return; }
    }
    send('Fetch.fulfillRequest', { requestId, responseCode: 200, body: body.toString('base64'), responseHeaders: [
      { name: 'Content-Type', value: mime(new URL(request.url).pathname) }, { name: 'Access-Control-Allow-Origin', value: '*' }] });
  } else if (d.id && pending.has(d.id)) { pending.get(d.id)(d); pending.delete(d.id); }
};
// plan.block: URL patterns to fail at once, such as "*fonts.googleapis.com*" when the network cannot reach a host:
// a request that hangs stops the page from ever finishing its load.
if (plan.block?.length) { await send('Network.enable'); await send('Network.setBlockedURLs', { urls: plan.block }); }
if (plan.proxyHosts?.length) await send('Fetch.enable', { patterns: plan.proxyHosts.map((urlPattern) => ({ urlPattern })) });
const metrics = (height) => send('Emulation.setDeviceMetricsOverride', { width: vp.width, height, deviceScaleFactor: vp.scale, mobile: vp.mobile });
await metrics(vp.height);

const visibleText = (t) => '[...document.querySelectorAll("body *")].some(e => e.childElementCount === 0 && e.offsetParent && e.textContent.trim() === ' + J(t) + ')';
async function waitFor(expr, ms = 30000) { for (let t = 0; t < ms; t += 250) { if (await ev(expr)) return true; await sleep(250); } console.log('timed out waiting for', expr.slice(0, 120)); return false; }
async function settle() { await waitFor('document.readyState === "complete"'); await sleep(plan.settleMs ?? 1200); }

const manifest = {};
const actions = {
  async go(p, s) { await send('Page.navigate', { url: new URL(p, plan.base).href }); await sleep(500); await settle(); if (s.waitText) await waitFor(visibleText(s.waitText)); },
  // Clicks the smallest visible button, link, label or option whose text contains [t].
  async click(t) {
    const ok = await ev('(() => { const e = [...document.querySelectorAll("a, button, [role=button], [role=option], [role=tab], label, summary")].filter(e => e.offsetParent && e.textContent.replace(/\\s+/g, " ").includes(' + J(t) + ')).sort((a, b) => a.textContent.length - b.textContent.length)[0]; if (!e) return false; e.click(); return true; })()');
    if (!ok) console.log('nothing to click:', t);
    await settle();
  },
  // Types into the input whose label starts with [label], or whose aria-label or placeholder is [label].
  async type([label, value]) {
    const ok = await ev('(() => { const l = [...document.querySelectorAll("label")].find(l => l.textContent.trim().startsWith(' + J(label) + ')); const i = (l && (l.control || document.getElementById(l.htmlFor))) || document.querySelector("[aria-label=" + ' + J(J(label)) + ' + "], [placeholder=" + ' + J(J(label)) + ' + "]"); if (!i) return false; i.focus(); i.select?.(); return true; })()');
    if (!ok) console.log('no input:', label);
    await send('Input.insertText', { text: value });
    await sleep(600);
  },
  // {"storage": {"kind": "session"|"local", "key": "...", "value": "..." or any JSON}}: set on the current origin.
  async storage({ kind = 'session', key, value }) {
    await ev(kind + 'Storage.setItem(' + J(key) + ', ' + J(typeof value === 'string' ? value : J(value)) + ')');
  },
  async eval(js) { await ev(js); await sleep(300); },
  async wait(v) { if (typeof v === 'number') await sleep(v); else await waitFor(visibleText(v)); },
  async shot(name) {
    await ev('document.activeElement?.blur()');
    const css = [...(plan.hide || []).map((s) => s + '{display:none!important}'), ...(plan.blank || []).map((s) => s + '{visibility:hidden!important}')].join('');
    await ev('(() => { let s = document.getElementById("flow-map-css"); if (!s) { s = document.createElement("style"); s.id = "flow-map-css"; document.head.append(s); } s.textContent = ' + J(css) + '; })()');
    await sleep(300);
    // A page longer than the screen is captured whole, so buttons below the fold are in the picture.
    const h = Math.max(vp.height, await ev('Math.ceil(document.documentElement.scrollHeight)'));
    if (h > vp.height) { await metrics(h); await sleep(600); }
    const r = await send('Page.captureScreenshot', { format: 'webp', quality: 82 });
    fs.writeFileSync(path.join(outDir, name + '.webp'), Buffer.from(r.result.data, 'base64'));
    const els = await ev('[...document.querySelectorAll("a, button, [role=button], [role=option], [role=tab], h1, h2, input, select, textarea, label, summary")].filter(e => e.getClientRects().length).map(e => { const r = e.getBoundingClientRect(); return [(e.textContent || e.getAttribute("aria-label") || e.value || e.placeholder || "").trim().replace(/\\s+/g, " ").slice(0, 80), Math.round(r.left), Math.round(r.top + scrollY), Math.round(r.width), Math.round(r.height)]; }).filter(e => e[0] && e[3] > 0 && e[4] > 0)');
    manifest[name] = { url: await ev('location.pathname + location.search'), h, els };
    if (h > vp.height) { await metrics(vp.height); await sleep(300); }
    console.log('shot', name, manifest[name].url, h + 'px', els.length + ' elements');
  },
};

try {
  for (const s of plan.steps) {
    const [k] = Object.keys(s).filter((k) => k !== 'waitText');
    if (!actions[k]) throw new Error('unknown step ' + J(s));
    await actions[k](s[k], s);
  }
} catch (e) { console.log('error:', e.stack); process.exitCode = 1; }
fs.writeFileSync(path.join(outDir, 'manifest.json'), J(manifest));
if (cdnFailed) console.log(cdnFailed + ' proxied requests failed');
await stop();
process.exit();
