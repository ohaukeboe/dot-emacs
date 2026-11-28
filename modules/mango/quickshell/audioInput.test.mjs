// Build-time test of audioInput.mjs (mango-audio-input-test in
// modules/mango/quickshell.nix): node audioInput.test.mjs
// Each block names the contract items of
// specs/021-echo-cancel-switch/contracts/audio-input.md it covers.
import assert from "node:assert/strict";
import * as Mic from "./audioInput.mjs";

const builtin = { name: "alsa_input.pci-0000_00_1f.3.analog-stereo",
  description: "Built-in Audio Analog Stereo", virtual: false };
const jabra = { name: "alsa_input.usb-Jabra_Evolve2_65.mono-fallback",
  description: "Jabra Evolve2 65 Mono", virtual: false };
const ec = { name: "echo-cancel-source", description: "Echo Cancellation Source", virtual: true };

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
  sources: [builtin, jabra, ec],
  hidden: [],
  defaultSource: builtin.name,
  capture: { id: 39, pin: null, from: builtin.name },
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
assert.deepEqual(Mic.appTarget(on, null), { label: "Default", echoCancelled: true });
assert.deepEqual(Mic.appTarget(off, null), { label: "Default", echoCancelled: false });
assert.deepEqual(Mic.appTarget(on, ec.name), { label: "Echo cancelled", echoCancelled: true });
assert.deepEqual(Mic.appTarget(on, jabra.name),
  { label: "Jabra Evolve2 65 Mono", echoCancelled: false });
assert.equal(Mic.view(on).appDefault, "Built-in Audio Analog Stereo, echo cancelled");
assert.equal(Mic.view(off).appDefault, "Built-in Audio Analog Stereo");

// Item 2: a machine without echo cancellation behaves as before.
const plain = picture({ enabled: false, sources: [builtin, jabra], capture: null });
const pv = Mic.view(plain);
assert.equal(pv.showSwitch, false);
assert.equal(pv.on, false);
assert.equal(pv.active, builtin.name);
assert.equal(pv.detail, "Built-in Audio Analog Stereo");
assert.deepEqual(Mic.toggle(plain), []);
assert.deepEqual(Mic.pick(plain, jabra.name), [{ setDefault: jabra.name }]);

console.log("audioInput: all checks passed");
