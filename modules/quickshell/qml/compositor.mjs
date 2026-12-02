// What the rail knows about the compositor, as pure functions
// (specs/024-umbriel-session, contracts/compositor.md). Compositor.qml runs
// the programs and keeps the state; this turns their output into the shapes
// the rail draws, and touches neither QML nor any process.
// Tested at build time by compositor.test.mjs (rail-compositor-test).
//
// Workspace: { index, label, active, urgent, clients, layout }
//   index   1-based position on its output (a Mango tag number)
//   label   what the active pill shows
//   layout  a glyph key of Bar.qml's layoutGlyphs, "?" for an unknown layout
// Window:   { appId, place }, keyed by the id the screen-share chooser uses
// The Umbriel shapes follow src/server/ipc_commands.cpp of the packaged Umbriel.

function parse(text) {
  try {
    return JSON.parse(text);
  } catch (e) {
    return undefined;
  }
}

const byIndex = (a, b) => a.index - b.index;

// One `mmsg watch all-tags` line: output name to its tags. null when the
// line does not parse or has no all_tags, so the caller keeps what it had.
export function mangoTags(line) {
  const data = parse(line);
  if (!Array.isArray(data?.all_tags)) return null;
  const next = {};
  for (const m of data.all_tags)
    next[m.monitor] = (m.tags ?? []).map(t => ({
      index: t.index,
      label: String(t.index),
      active: t.is_active === true,
      urgent: t.is_urgent === true,
      clients: t.client_count ?? 0,
      // Mango's layout symbol for the tag: "T", "S", "DW", ... (mmsg get layouts).
      layout: t.layout ?? "",
    })).sort(byIndex);
  return next;
}

// `mmsg get all-clients`: windows by foreign_toplevel_id.
export function mangoWindows(text) {
  const next = {};
  for (const c of parse(text)?.clients ?? [])
    next[c.foreign_toplevel_id] = {
      appId: c.appid ?? "",
      place: (c.tags ?? []).length > 0 ? "tag " + c.tags.join(",") : "",
    };
  return next;
}

// The workspaces a rail island draws: occupied ones and the active one.
// Hides Umbriel's trailing empty workspace as it hides empty Mango tags.
export function shown(list) {
  return (list ?? []).filter(w => w.clients > 0 || w.active);
}

// Umbriel's layout modes as glyph keys of Bar.qml (specs/024 research R6).
const umbrielLayouts = { scrolling: "S", master: "T", dwindle: "DW", stacking: "ST" };

// The glyph key for a layout. Mango already reports glyph keys; an Umbriel
// layout the rail has no glyph for draws the fallback ("?").
export function layoutSymbol(kind, layout) {
  if (kind === "mango") return layout;
  return umbrielLayouts[layout] ?? "?";
}

// One `umbriel subscribe workspaces,outputs` line applied to the state
// { workspaces, focusedOutput, ids }: each event is a full snapshot of its
// family. ids maps a workspace id to its label, for window rows. A line
// that does not parse, an error and an unknown event return state as is.
export function umbrielEvent(line, state) {
  const msg = parse(line);
  if (!Array.isArray(msg?.data)) return state;
  if (msg.event === "workspaces") {
    const workspaces = {};
    const ids = {};
    for (const w of msg.data) {
      const label = w.named === true && w.name ? w.name : String(w.index);
      ids[w.id] = label;
      if (!workspaces[w.output]) workspaces[w.output] = [];
      workspaces[w.output].push({
        index: w.index,
        label,
        active: w.active === true,
        urgent: w.urgent === true,
        clients: w.window_count ?? 0,
        layout: layoutSymbol("umbriel", w.layout ?? ""),
      });
    }
    for (const list of Object.values(workspaces)) list.sort(byIndex);
    return Object.assign({}, state, { workspaces, ids });
  }
  if (msg.event === "outputs")
    return Object.assign({}, state, { focusedOutput: msg.data.find(o => o.focused === true)?.name ?? "" });
  return state;
}

// `umbriel windows --json` (the bare array; the socket's { ok } also reads):
// windows by id, the ext-foreign-toplevel identifier the portal's chooser
// gets, with the label of their workspace.
export function umbrielWindows(text, state) {
  const data = parse(text);
  const list = Array.isArray(data) ? data : Array.isArray(data?.ok) ? data.ok : [];
  const next = {};
  for (const w of list) {
    const label = state?.ids?.[w.workspace];
    next[w.id] = { appId: w.app_id ?? "", place: label ? "workspace " + label : "" };
  }
  return next;
}

// Umbriel's own settings of a display that the displays card offers
// (specs/018 contracts/displays.md, "Umbriel settings"): field to the key of
// an [output.<name>] section, with the defaults of `umbriel config schema`.
export const umbrielKeys = {
  vrr: "vrr", hdr: "hdr", colorProfile: "color_profile", sdrGamut: "sdr_gamut", bitDepth: "bit_depth",
};
export const umbrielDefaults = {
  vrr: "disabled", hdr: "off", colorProfile: "none", sdrGamut: "native", bitDepth: 8,
};

const lower = (s) => String(s).toLowerCase();

// The [output.<name>] section that configures an `umbriel outputs --json`
// entry among the section names of the config, "" for none. A section named
// by monitor identity ("Make Model Serial", config_name) wins over one named
// by connector, as a whole section; both match case-insensitively. A display
// with no make, model or serial answers only to its connector.
export function umbrielSection(output, sections) {
  const known = !!(output.make || output.model || output.serial);
  const byIdentity = known ? sections.find(s => lower(s) === lower(output.config_name ?? "")) : undefined;
  return byIdentity ?? sections.find(s => lower(s) === lower(output.name)) ?? "";
}

// `umbriel outputs --json`, `umbriel color --json` and
// `umbriel config get --json output`, one JSON document per line in any
// order (the last is absent when no output section exists): output name to
// { section, hdrCapable, vrr, hdr, colorProfile, sdrGamut, bitDepth }.
// section is where a change goes: the section that applies now, else the
// display's identity, else its connector. hdrCapable: the display takes PQ.
export function umbrielDisplays(text) {
  let outputs = [], color = [], table = {};
  for (const line of String(text).split("\n")) {
    const doc = parse(line);
    if (Array.isArray(doc)) outputs = doc;
    else if (Array.isArray(doc?.outputs)) color = doc.outputs;
    else if (doc?.value && typeof doc.value === "object") table = doc.value;
  }
  const sections = Object.keys(table);
  const next = {};
  for (const o of outputs) {
    const known = !!(o.make || o.model || o.serial);
    const section = umbrielSection(o, sections) || (known && o.config_name ? o.config_name : o.name);
    const values = table[section] ?? {};
    const entry = { section };
    for (const [field, key] of Object.entries(umbrielKeys))
      entry[field] = values[key] ?? umbrielDefaults[field];
    const c = color.find(x => x.name === o.name);
    entry.hdrCapable = (c?.supported_transfer_functions ?? []).includes("PQ");
    next[o.name] = entry;
  }
  return next;
}

// The `umbriel config set` key and TOML value of each change
// { section, field, value }, flat: key, value, key, value, ...
export function umbrielSetArgs(changes) {
  const quoted = (s) => '"' + String(s).replace(/[\\"]/g, c => "\\" + c) + '"';
  const out = [];
  for (const c of changes)
    out.push("output." + quoted(c.section) + "." + umbrielKeys[c.field],
      typeof c.value === "number" ? String(c.value) : quoted(c.value));
  return out;
}
