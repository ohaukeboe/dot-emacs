// Puts the screenshots and their element places from capture.mjs into a flow-map page.
// Usage: node build.mjs <page.html> <shots-dir> <out.html>
// <page.html> is a copy of ../assets/template.html with the app's flows written in; it still holds
// "const IMG=/*IMG*/{};" and "const MAN=/*MAN*/{};", which this fills in.
import fs from 'node:fs';
import path from 'node:path';

const [, , page, dir, out] = process.argv;
if (!page || !dir || !out) { console.error('usage: node build.mjs <page.html> <shots-dir> <out.html>'); process.exit(2); }
const manifest = JSON.parse(fs.readFileSync(path.join(dir, 'manifest.json'), 'utf8'));
const IMG = {}, MAN = {};
for (const [name, m] of Object.entries(manifest)) {
  IMG[name] = fs.readFileSync(path.join(dir, name + '.webp')).toString('base64');
  MAN[name] = { h: m.h, els: m.els };
}
let html = fs.readFileSync(page, 'utf8');
for (const [mark, data] of [['/*IMG*/{}', IMG], ['/*MAN*/{}', MAN]]) {
  if (!html.includes(mark)) throw new Error(page + ' has no ' + mark);
  html = html.replace(mark, () => JSON.stringify(data));
}
fs.writeFileSync(out, html);
console.log('wrote', out, Math.round(html.length / 1024) + ' KiB,', Object.keys(IMG).length, 'screens');
