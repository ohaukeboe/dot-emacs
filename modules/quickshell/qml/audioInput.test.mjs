// Build-time test of audioInput.mjs (rail-audio-input-test in
// modules/quickshell/default.nix): node audioInput.test.mjs
// Each block names the contract items it covers: 1 to 14 from
// specs/021-echo-cancel-switch/contracts/audio-input.md, 15 to 28 from
// specs/022-voice-noise-suppression/contracts/audio-input.md.
import assert from "node:assert/strict";
import * as Mic from "./audioInput.mjs";

const builtin = { name: "alsa_input.pci-0000_00_1f.3.analog-stereo",
  description: "Built-in Audio Analog Stereo", virtual: false };
const jabra = { name: "alsa_input.usb-Jabra_Evolve2_65.mono-fallback",
  description: "Jabra Evolve2 65 Mono", virtual: false };
const ec = { name: "echo-cancel-source", description: "Echo Cancellation Source", virtual: true };
const ns = { name: "noise-suppress-source", description: "Noise Suppression Source", virtual: true };

function deepFreeze(o) {
  if (o && typeof o === "object") {
    Object.values(o).forEach(deepFreeze);
    Object.freeze(o);
  }
  return o;
}

// Frozen, so any mutation throws (item 14).
const picture = (over = {}) => deepFreeze(Object.assign({
  enabled: true,
  ecSource: ec.name,
  sources: [builtin, jabra, ec, ns],
  hidden: [],
  defaultSource: builtin.name,
  capture: { id: 39, pin: null, from: builtin.name },
  nsEnabled: true,
  nsSource: ns.name,
  nsCapture: { id: 41, pin: null, from: builtin.name },
}, over));

const off = picture();
const on = picture({ defaultSource: ec.name });
const names = (list) => list.map((s) => s.name);

// Items 3, 4, 5: switch position and the order of its actions.
assert.equal(Mic.view(off).on, false);
assert.equal(Mic.view(on).on, true);
assert.equal(Mic.view(picture({ defaultSource: ec.name, capture: null })).on, false,
  "no capture stream: not available, so not on");
assert.equal(Mic.view(picture({ defaultSource: ec.name, sources: [builtin, jabra] })).on, false,
  "no echo-cancel source: not on");
assert.deepEqual(Mic.toggle(off),
  [{ pin: 39, target: builtin.name }, { setDefault: ec.name }]);
assert.deepEqual(Mic.toggle(on), [{ setDefault: builtin.name }, { unpin: 39 }]);
assert.deepEqual(Mic.toggle(picture({ capture: null })), [], "unavailable: switch does nothing");
assert.deepEqual(
  Mic.toggle(picture({ defaultSource: ec.name, capture: { id: 39, pin: jabra.name, from: jabra.name } })),
  [{ setDefault: jabra.name }, { unpin: 39 }], "off keeps the mic AEC was reading");

// Item 10: the row's status line.
assert.equal(Mic.view(on).detail, "Echo cancelled · Built-in Audio Analog Stereo");
assert.equal(Mic.view(off).detail, "Built-in Audio Analog Stereo");
assert.equal(Mic.view(picture({ sources: [builtin, jabra] })).detail,
  "Echo cancel unavailable · Built-in Audio Analog Stereo");
assert.equal(Mic.view(picture({ sources: [ec], defaultSource: ec.name })).detail, "No microphone");

// Item 1: virtual sources are never listed, not even hidden or default.
for (const p of [off, on, picture({ hidden: [ec.name] })]) {
  const v = Mic.view(p);
  assert.ok(!names(v.shown).includes(ec.name));
  assert.ok(!names(v.hiddenMics).includes(ec.name));
}
assert.deepEqual(names(Mic.view(off).shown), [builtin.name, jabra.name]);

// Item 6: a pick re-pins when on, sets the default when off or unavailable.
assert.deepEqual(Mic.pick(on, jabra.name), [{ pin: 39, target: jabra.name }]);
assert.deepEqual(Mic.pick(off, jabra.name), [{ setDefault: jabra.name }]);
assert.deepEqual(Mic.pick(picture({ capture: null }), jabra.name), [{ setDefault: jabra.name }]);
assert.deepEqual(Mic.pick(off, builtin.name), [], "already the default");
assert.deepEqual(
  Mic.pick(picture({ defaultSource: ec.name, capture: { id: 39, pin: builtin.name, from: builtin.name } }),
    builtin.name), [], "already pinned and linked");
assert.deepEqual(Mic.pick(on, ec.name), [], "the virtual source is not a pick");
assert.deepEqual(
  Mic.pick(picture({ defaultSource: ec.name, capture: { id: 39, pin: "gone", from: builtin.name } }),
    builtin.name), [{ pin: 39, target: builtin.name }], "picking the fallback mic pins it");

// Item 7: when on, the linked mic wins over the pin.
assert.equal(Mic.view(picture({ defaultSource: ec.name,
  capture: { id: 39, pin: jabra.name, from: builtin.name } })).active, builtin.name);
assert.equal(Mic.view(picture({ defaultSource: ec.name,
  capture: { id: 39, pin: "alsa_input.gone", from: builtin.name } })).active, builtin.name);
assert.equal(Mic.view(picture({ defaultSource: ec.name,
  capture: { id: 39, pin: null, from: ec.name } })).active, null,
  "a link from a virtual node is not a mic");

// Item 8: nothing linked yet, so the pin if present, else no mic.
assert.equal(Mic.view(picture({ defaultSource: ec.name,
  capture: { id: 39, pin: jabra.name, from: null } })).active, jabra.name);
const none = Mic.view(picture({ defaultSource: ec.name,
  capture: { id: 39, pin: "alsa_input.gone", from: null } }));
assert.equal(none.active, null);
assert.equal(none.detail, "No microphone");

// Item 9: another tool set a real mic as default.
const external = Mic.view(picture({ defaultSource: jabra.name,
  capture: { id: 39, pin: builtin.name, from: builtin.name } }));
assert.equal(external.on, false);
assert.equal(external.active, jabra.name);

// Item 11: a hidden mic in use stays listed.
const hiddenActive = Mic.view(picture({ hidden: [builtin.name, jabra.name] }));
assert.deepEqual(names(hiddenActive.shown), [builtin.name]);
assert.deepEqual(names(hiddenActive.hiddenMics), [jabra.name]);

// Items 12, 13: what apps are told.
assert.deepEqual(Mic.appTarget(on, null),
  { label: "Default", echoCancelled: true, noiseSuppressed: false });
assert.deepEqual(Mic.appTarget(off, null),
  { label: "Default", echoCancelled: false, noiseSuppressed: false });
assert.deepEqual(Mic.appTarget(on, ec.name),
  { label: "Echo cancelled", echoCancelled: true, noiseSuppressed: false });
assert.deepEqual(Mic.appTarget(on, jabra.name),
  { label: "Jabra Evolve2 65 Mono", echoCancelled: false, noiseSuppressed: false });
assert.equal(Mic.view(on).appDefault, "Built-in Audio Analog Stereo, echo cancelled");
assert.equal(Mic.view(off).appDefault, "Built-in Audio Analog Stereo");

// Item 2: a machine without echo cancellation behaves as before.
const plain = picture({ enabled: false, sources: [builtin, jabra], capture: null,
  nsEnabled: false, nsCapture: null });
const pv = Mic.view(plain);
assert.equal(pv.showSwitch, false);
assert.equal(pv.on, false);
assert.equal(pv.active, builtin.name);
assert.equal(pv.detail, "Built-in Audio Analog Stereo");
assert.deepEqual(Mic.toggle(plain), []);
assert.deepEqual(Mic.pick(plain, jabra.name), [{ setDefault: jabra.name }]);

// ---- specs/022-voice-noise-suppression ----------------------------------

const nsOff = off;
const nsOnly = picture({ defaultSource: ns.name,
  capture: { id: 39, pin: builtin.name, from: builtin.name },
  nsCapture: { id: 41, pin: builtin.name, from: builtin.name } });
const both = picture({ defaultSource: ns.name,
  capture: { id: 39, pin: builtin.name, from: builtin.name },
  nsCapture: { id: 41, pin: ec.name, from: ec.name } });

// Item 15: the NS source is never listed.
for (const p of [nsOff, nsOnly, both, picture({ hidden: [ns.name] })]) {
  const v = Mic.view(p);
  assert.ok(!names(v.shown).includes(ns.name));
  assert.ok(!names(v.hiddenMics).includes(ns.name));
}

// Item 16: NS disabled for the machine.
const noNs = picture({ nsEnabled: false, nsCapture: null, sources: [builtin, jabra, ec] });
assert.equal(Mic.view(noNs).nsShowSwitch, false);
assert.equal(Mic.view(noNs).nsOn, false);
assert.deepEqual(Mic.toggleNoise(noNs), []);
assert.equal(Mic.view(noNs).detail, "Built-in Audio Analog Stereo");

// Item 17: NS on only when available and the default.
assert.equal(Mic.view(nsOff).nsOn, false);
assert.equal(Mic.view(nsOnly).nsOn, true);
assert.equal(Mic.view(picture({ defaultSource: ns.name, nsCapture: null })).nsOn, false,
  "no NS capture: not available");
assert.equal(Mic.view(picture({ defaultSource: ns.name, sources: [builtin, jabra, ec] })).nsOn,
  false, "no NS source: not available");

// Item 18: EC on through the NS stage.
assert.equal(Mic.view(both).on, true);
assert.equal(Mic.view(both).nsOn, true);
assert.equal(Mic.view(nsOnly).on, false);
assert.equal(Mic.view(both).active, builtin.name);
assert.equal(Mic.view(nsOnly).active, builtin.name);

// Item 19: toggleNoise, all four rows of research R2.
assert.deepEqual(Mic.toggleNoise(nsOff), [
  { pin: 41, target: builtin.name }, { pin: 39, target: builtin.name },
  { setDefault: ns.name }], "NS on, AEC off");
assert.deepEqual(Mic.toggleNoise(on), [
  { pin: 41, target: ec.name }, { setDefault: ns.name }], "NS on, AEC on");
assert.deepEqual(Mic.toggleNoise(nsOnly), [
  { setDefault: builtin.name }, { unpin: 41 }, { unpin: 39 }], "NS off, AEC off");
assert.deepEqual(Mic.toggleNoise(both), [
  { setDefault: ec.name }, { unpin: 41 }], "NS off, AEC on");
assert.deepEqual(Mic.toggleNoise(picture({ nsCapture: null })), [], "NS unavailable");

// Item 20: the EC switch while NS is on.
assert.deepEqual(Mic.toggle(nsOnly), [
  { pin: 39, target: builtin.name }, { pin: 41, target: ec.name }], "AEC on, NS on");
assert.deepEqual(Mic.toggle(both), [{ pin: 41, target: builtin.name }], "AEC off, NS on");

// Item 22: a pick pins the head stage (and keeps EC on the same mic, R4).
assert.deepEqual(Mic.pick(both, jabra.name), [{ pin: 39, target: jabra.name }]);
assert.deepEqual(Mic.pick(nsOnly, jabra.name),
  [{ pin: 41, target: jabra.name }, { pin: 39, target: jabra.name }]);
assert.deepEqual(Mic.pick(nsOnly, builtin.name), [], "already the NS input");
assert.deepEqual(Mic.pick(nsOnly, ns.name), [], "the NS source is not a pick");

// Item 24: status line for every row.
assert.equal(Mic.view(both).detail, "Echo and noise removed · Built-in Audio Analog Stereo");
assert.equal(Mic.view(on).detail, "Echo cancelled · Built-in Audio Analog Stereo");
assert.equal(Mic.view(nsOnly).detail, "Noise suppressed · Built-in Audio Analog Stereo");
assert.equal(Mic.view(nsOff).detail, "Built-in Audio Analog Stereo");
assert.equal(Mic.view(picture({ nsCapture: null })).detail,
  "Noise suppression unavailable · Built-in Audio Analog Stereo");
assert.equal(Mic.view(picture({ capture: null, nsCapture: null })).detail,
  "Echo cancel unavailable · Built-in Audio Analog Stereo", "EC text wins");

// Items 25, 26: what apps are told.
assert.deepEqual(Mic.appTarget(both, null),
  { label: "Default", echoCancelled: true, noiseSuppressed: true });
assert.deepEqual(Mic.appTarget(nsOnly, null),
  { label: "Default", echoCancelled: false, noiseSuppressed: true });
assert.deepEqual(Mic.appTarget(both, ns.name),
  { label: "Noise suppressed", echoCancelled: true, noiseSuppressed: true });
assert.deepEqual(Mic.appTarget(nsOnly, ns.name),
  { label: "Noise suppressed", echoCancelled: false, noiseSuppressed: true });
assert.deepEqual(Mic.appTarget(both, jabra.name),
  { label: "Jabra Evolve2 65 Mono", echoCancelled: false, noiseSuppressed: false });
assert.equal(Mic.view(both).appDefault,
  "Built-in Audio Analog Stereo, echo cancelled, noise suppressed");
assert.equal(Mic.view(nsOnly).appDefault, "Built-in Audio Analog Stereo, noise suppressed");

// Item 27: repair only in the loop state.
const loop = picture({ defaultSource: ns.name,
  capture: { id: 39, pin: null, from: ns.name },
  nsCapture: { id: 41, pin: null, from: ec.name } });
assert.deepEqual(Mic.repair(loop), [{ pin: 39, target: builtin.name }]);
for (const p of [nsOff, on, nsOnly, both, noNs, plain]) assert.deepEqual(Mic.repair(p), []);

// Item 28: no EC on the machine, NS still works.
const nsNoEc = picture({ enabled: false, sources: [builtin, jabra, ns], capture: null });
assert.deepEqual(Mic.toggle(nsNoEc), []);
assert.deepEqual(Mic.toggleNoise(nsNoEc),
  [{ pin: 41, target: builtin.name }, { setDefault: ns.name }]);
const nsNoEcOn = picture({ enabled: false, sources: [builtin, jabra, ns], capture: null,
  defaultSource: ns.name, nsCapture: { id: 41, pin: builtin.name, from: builtin.name } });
assert.equal(Mic.view(nsNoEcOn).detail, "Noise suppressed · Built-in Audio Analog Stereo");
assert.deepEqual(Mic.toggleNoise(nsNoEcOn), [{ setDefault: builtin.name }, { unpin: 41 }]);

// Items 21, 23: simulate every click sequence. The applied state never puts
// NS before EC or pins a capture to its own source, and the mic in use never
// changes. In the simulation a capture links to whatever it is pinned to.
function apply(p, actions) {
  const q = structuredClone(p);
  for (const a of actions) {
    if (a.setDefault !== undefined) q.defaultSource = a.setDefault;
    for (const key of ["capture", "nsCapture"]) {
      const c = q[key];
      if (!c) continue;
      if (a.pin === c.id) { c.pin = a.target; c.from = a.target; }
      if (a.unpin === c.id) c.pin = null;
    }
  }
  // An unpinned capture follows the default, never its own source.
  if (q.capture && q.capture.pin == null && q.defaultSource !== ec.name) q.capture.from = q.defaultSource;
  if (q.nsCapture && q.nsCapture.pin == null && q.defaultSource !== ns.name) q.nsCapture.from = q.defaultSource;
  return deepFreeze(q);
}
function checkChain(p, why) {
  assert.notEqual(p.capture?.pin, ec.name, why + ": EC pinned to itself");
  assert.notEqual(p.nsCapture?.pin, ns.name, why + ": NS pinned to itself");
  assert.notEqual(p.capture?.pin, ns.name, why + ": NS before EC");
}
const clicks = {
  ec: (p) => Mic.toggle(p),
  ns: (p) => Mic.toggleNoise(p),
  jabra: (p) => Mic.pick(p, jabra.name),
  builtin: (p) => Mic.pick(p, builtin.name),
};
function walk(p, depth, path) {
  checkChain(p, path);
  if (depth === 0) return;
  const before = Mic.view(p);
  for (const [name, click] of Object.entries(clicks)) {
    const q = apply(p, click(p));
    const after = Mic.view(q);
    const why = path + " " + name;
    if (name === "ec" || name === "ns") {
      assert.equal(after.active, before.active, why + ": mic changed");
      assert.equal(after.on, name === "ec" ? !before.on : before.on, why + ": EC switch");
      assert.equal(after.nsOn, name === "ns" ? !before.nsOn : before.nsOn, why + ": NS switch");
    } else {
      assert.equal(after.active, name === "jabra" ? jabra.name : builtin.name, why + ": pick");
      assert.equal(after.on, before.on, why + ": pick moved EC");
      assert.equal(after.nsOn, before.nsOn, why + ": pick moved NS");
    }
    assert.deepEqual(Mic.repair(q), [], why + ": the panel made a loop");
    walk(q, depth - 1, why);
  }
}
walk(off, 4, "start");
walk(picture({ defaultSource: jabra.name, capture: { id: 39, pin: null, from: jabra.name },
  nsCapture: { id: 41, pin: null, from: jabra.name } }), 3, "jabra");

console.log("audioInput: all checks passed");
