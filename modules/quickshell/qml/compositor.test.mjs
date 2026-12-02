// Build-time test of compositor.mjs (rail-compositor-test in
// modules/quickshell/default.nix): node compositor.test.mjs
// Covers specs/024-umbriel-session/contracts/compositor.md. The Umbriel
// fixtures follow src/server/ipc_commands.cpp of the packaged Umbriel
// (workspaces and windows entries) and its subscribe framing.
import assert from "node:assert/strict";
import * as C from "./compositor.mjs";

// --- Mango ---

const allTags = JSON.stringify({
  all_tags: [
    { monitor: "eDP-1", tags: [
      { index: 2, is_active: false, is_urgent: true, client_count: 1, layout: "S" },
      { index: 1, is_active: true, is_urgent: false, client_count: 2, layout: "T" },
      { index: 3, is_active: false, is_urgent: false, client_count: 0, layout: "T" },
    ] },
    { monitor: "DP-1", tags: [{ index: 1, is_active: true }] },
  ],
});

{
  const m = C.mangoTags(allTags);
  assert.deepEqual(m["eDP-1"], [
    { index: 1, label: "1", active: true, urgent: false, clients: 2, layout: "T" },
    { index: 2, label: "2", active: false, urgent: true, clients: 1, layout: "S" },
    { index: 3, label: "3", active: false, urgent: false, clients: 0, layout: "T" },
  ]);
  // Missing fields read as Tags.apply read them.
  assert.deepEqual(m["DP-1"], [
    { index: 1, label: "1", active: true, urgent: false, clients: 0, layout: "" },
  ]);
}

// A line that does not parse or has no all_tags keeps the last snapshot.
assert.equal(C.mangoTags("not json"), null);
assert.equal(C.mangoTags(JSON.stringify({ monitors: [] })), null);
assert.equal(C.mangoTags(""), null);

// Shown: occupied workspaces and the active one.
{
  const shown = C.shown(C.mangoTags(allTags)["eDP-1"]);
  assert.deepEqual(shown.map(w => w.index), [1, 2]);
  assert.deepEqual(C.shown(undefined), []);
}

// Mango windows: keyed by foreign_toplevel_id, place from the tags.
{
  const w = C.mangoWindows(JSON.stringify({ clients: [
    { foreign_toplevel_id: "a1", appid: "emacs", tags: [2] },
    { foreign_toplevel_id: "b2", appid: "foot", tags: [1, 3] },
    { foreign_toplevel_id: "c3" },
  ] }));
  assert.deepEqual(w, {
    a1: { appId: "emacs", place: "tag 2" },
    b2: { appId: "foot", place: "tag 1,3" },
    c3: { appId: "", place: "" },
  });
  assert.deepEqual(C.mangoWindows("garbage"), {});
}

// Mango symbols pass through.
for (const s of ["T", "S", "DW", "VK", "M"]) assert.equal(C.layoutSymbol("mango", s), s);
assert.equal(C.layoutSymbol("mango", ""), "");

// --- Umbriel ---

// One `umbriel subscribe workspaces,outputs` line per event, as
// src/server/ipc.cpp frames it.
const ws = (o) => Object.assign({
  id: "ws-1", name: "1", named: false, index: 1, output: "eDP-1", active: false,
  previous: false, focused: false, occupied: false, window_count: 0,
  focused_window: "", urgent: false, layout: "scrolling", layout_override: false,
}, o);
const workspacesLine = JSON.stringify({ event: "workspaces", data: [
  ws({ id: "a", index: 2, window_count: 1, occupied: true, urgent: true, layout: "master" }),
  ws({ id: "b", index: 1, active: true, focused: true, window_count: 2, occupied: true }),
  ws({ id: "c", index: 3, name: "WEB", named: true, window_count: 1, occupied: true, layout: "dwindle" }),
  // The trailing empty workspace a dynamic output keeps.
  ws({ id: "d", index: 4 }),
  ws({ id: "e", index: 1, output: "DP-1", active: true, layout: "stacking" }),
] });
const outputsLine = JSON.stringify({ event: "outputs", data: [
  { name: "eDP-1", enabled: true, focused: false },
  { name: "DP-1", enabled: true, focused: true },
] });
const empty = { workspaces: {}, focusedOutput: "", ids: {} };

{
  const s = C.umbrielEvent(workspacesLine, empty);
  assert.deepEqual(s.workspaces["eDP-1"], [
    { index: 1, label: "1", active: true, urgent: false, clients: 2, layout: "S" },
    { index: 2, label: "2", active: false, urgent: true, clients: 1, layout: "T" },
    { index: 3, label: "WEB", active: false, urgent: false, clients: 1, layout: "DW" },
    { index: 4, label: "4", active: false, urgent: false, clients: 0, layout: "S" },
  ]);
  assert.deepEqual(s.workspaces["DP-1"].map(w => w.layout), ["ST"]);
  // The island hides the trailing empty workspace.
  assert.deepEqual(C.shown(s.workspaces["eDP-1"]).map(w => w.index), [1, 2, 3]);
  // Workspace ids, for the picker's window rows.
  assert.equal(s.ids.c, "WEB");
  assert.equal(s.ids.a, "2");

  // outputs sets the focused screen and leaves workspaces alone.
  const t = C.umbrielEvent(outputsLine, s);
  assert.equal(t.focusedOutput, "DP-1");
  assert.equal(t.workspaces, s.workspaces);

  // A snapshot replaces the whole map.
  const u = C.umbrielEvent(JSON.stringify({ event: "workspaces", data: [ws({ output: "DP-2", active: true })] }), t);
  assert.deepEqual(Object.keys(u.workspaces), ["DP-2"]);
  assert.equal(u.focusedOutput, "DP-1");
}

// Lines that change nothing: an unknown event, a broken line, an error,
// a workspaces event without an array.
for (const line of [
  JSON.stringify({ event: "theme", data: {} }),
  "{ not json",
  JSON.stringify({ err: "unknown event family" }),
  JSON.stringify({ event: "workspaces", data: null }),
  "",
]) assert.equal(C.umbrielEvent(line, empty), empty);

// No focused output reads as "" (every screen).
assert.equal(C.umbrielEvent(JSON.stringify({ event: "outputs", data: [{ name: "eDP-1" }] }), empty).focusedOutput, "");

// Layouts: every Umbriel layout has a glyph key; anything else is "?".
assert.equal(C.layoutSymbol("umbriel", "scrolling"), "S");
assert.equal(C.layoutSymbol("umbriel", "master"), "T");
assert.equal(C.layoutSymbol("umbriel", "dwindle"), "DW");
assert.equal(C.layoutSymbol("umbriel", "stacking"), "ST");
assert.equal(C.layoutSymbol("umbriel", "spiral"), "?");
assert.equal(C.layoutSymbol("umbriel", ""), "?");

// Windows: `umbriel windows --json` prints the bare array (src/cli).
{
  const state = C.umbrielEvent(workspacesLine, empty);
  const w = C.umbrielWindows(JSON.stringify([
    { id: "w1", app_id: "emacs", title: "plan.md", workspace: "c" },
    { id: "w2", app_id: "foot", workspace: "b" },
    { id: "w3", app_id: "zen-beta", workspace: "gone" },
    { id: "w4", workspace: "" },
  ]), state);
  assert.deepEqual(w, {
    w1: { appId: "emacs", place: "workspace WEB" },
    w2: { appId: "foot", place: "workspace 1" },
    w3: { appId: "zen-beta", place: "" },
    w4: { appId: "", place: "" },
  });
  // The socket's { ok: [...] } form reads the same; garbage reads as none.
  assert.deepEqual(C.umbrielWindows(JSON.stringify({ ok: [{ id: "w1", app_id: "x" }] }), state),
    { w1: { appId: "x", place: "" } });
  assert.deepEqual(C.umbrielWindows("nope", state), {});
}

// --- Umbriel display settings ---

{
  const outputs = JSON.stringify([
    { name: "eDP-1", make: "Sharp Corporation", model: "LQ134N1JW52", serial: "",
      config_name: "Sharp Corporation LQ134N1JW52 Unknown" },
    { name: "DP-1", make: "Samsung Electric Company", model: "Odyssey G80SD", serial: "H1AK500000",
      config_name: "Samsung Electric Company Odyssey G80SD H1AK500000" },
    { name: "HDMI-A-1", make: "", model: "", serial: "", config_name: "Unknown Unknown Unknown" },
  ]);
  const color = JSON.stringify({ color_manager: true, outputs: [
    { name: "eDP-1", supported_transfer_functions: [] },
    { name: "DP-1", supported_transfer_functions: ["sRGB", "PQ"] },
  ] });
  const table = JSON.stringify({ override: false, value: {
    "dp-1": { hdr: "auto", scale: 1.25 },
    "samsung electric company odyssey g80sd h1ak500000": { vrr: "fullscreen", bit_depth: 10 },
    "Unknown Unknown Unknown": { vrr: "always" },
    "HDMI-A-1": { color_profile: "edid", sdr_gamut: "srgb" },
  } });
  const d = C.umbrielDisplays([color, table, outputs].join("\n"));
  // identity beats connector, as a whole section, case-insensitively
  assert.deepEqual(d["DP-1"], { section: "samsung electric company odyssey g80sd h1ak500000",
    vrr: "fullscreen", hdr: "off", colorProfile: "none", sdrGamut: "native", bitDepth: 10, hdrCapable: true });
  // no section: the identity, with the schema's defaults
  assert.deepEqual(d["eDP-1"], { section: "Sharp Corporation LQ134N1JW52 Unknown",
    vrr: "disabled", hdr: "off", colorProfile: "none", sdrGamut: "native", bitDepth: 8, hdrCapable: false });
  // a display with no identity answers only to its connector
  assert.equal(d["HDMI-A-1"].section, "HDMI-A-1");
  assert.equal(d["HDMI-A-1"].colorProfile, "edid");
  assert.equal(d["HDMI-A-1"].vrr, "disabled");
  // no output section at all, or no answer
  assert.equal(C.umbrielDisplays(outputs)["DP-1"].section, "Samsung Electric Company Odyssey G80SD H1AK500000");
  assert.deepEqual(C.umbrielDisplays(""), {});
  assert.deepEqual(C.umbrielSetArgs([
    { section: "Samsung Electric Company Odyssey G80SD H1AK500000", field: "vrr", value: "fullscreen_any" },
    { section: 'a"b', field: "bitDepth", value: 10 },
  ]), ['output."Samsung Electric Company Odyssey G80SD H1AK500000".vrr', '"fullscreen_any"',
    'output."a\\"b".bit_depth', "10"]);
}
