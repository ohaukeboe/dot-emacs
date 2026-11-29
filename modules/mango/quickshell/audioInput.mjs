// The Microphone list's rules with echo cancellation and noise suppression as
// two independent switches (specs/021-echo-cancel-switch,
// specs/022-voice-noise-suppression, and their contracts/audio-input.md).
// Pure: it takes the audio picture Rail.qml gathers and returns what to draw
// and which actions a click runs, and touches neither QML nor PipeWire.
// Tested at build time by audioInput.test.mjs (mango-audio-input-test).
//
// The voice chain is mic -> [EC] -> [NS] -> apps, built only from the default
// source and target.object pins (022 research R2).
//
// Picture: { enabled, ecSource, sources: [{ name, description, virtual }],
//            hidden: [name], defaultSource, capture: Capture | null,
//            nsEnabled, nsSource, nsCapture: Capture | null }
// Capture: { id, pin, from }
// Action:  { setDefault: name } | { pin: id, target: name } | { unpin: id }

const isPhysical = (s) => !s.virtual;

function find(p, name) {
  return name == null ? null : p.sources.find((s) => s.name === name) ?? null;
}

function physical(p, name) {
  const s = find(p, name);
  return s && isPhysical(s) ? s : null;
}

function firstPhysical(p) {
  return p.sources.find(isPhysical) ?? null;
}

// Echo cancellation is configured, its source exists and its capture stream
// is there to pin.
function available(p) {
  return !!p.enabled && find(p, p.ecSource) !== null && p.capture != null;
}

function nsAvailable(p) {
  return !!p.nsEnabled && find(p, p.nsSource) !== null && p.nsCapture != null;
}

function nsOn(p) {
  return nsAvailable(p) && p.defaultSource === p.nsSource;
}

// The node the NS capture reads from: linked, else pinned, if present.
function nsUpstream(p) {
  if (!p.nsCapture) return null;
  return find(p, p.nsCapture.from) ?? find(p, p.nsCapture.pin);
}

function nsReadsEc(p) {
  return nsUpstream(p)?.name === p.ecSource;
}

// EC is on when apps get its source directly, or through the NS stage.
function isOn(p) {
  return available(p) && (p.defaultSource === p.ecSource || (nsOn(p) && nsReadsEc(p)));
}

// The physical mic a capture reads from: what it is linked to, else what it
// is pinned to, if that mic is present (021 research R3, R4).
function inputOf(p, capture) {
  if (!capture) return null;
  return physical(p, capture.from) ?? physical(p, capture.pin);
}

function aecInput(p) {
  return inputOf(p, p.capture);
}

// The stage that reads the physical mic.
function head(p) {
  if (isOn(p)) return "ec";
  if (nsOn(p)) return "ns";
  return null;
}

function activeMic(p) {
  switch (head(p)) {
    case "ec": return aecInput(p);
    case "ns": return inputOf(p, p.nsCapture);
    default: return physical(p, p.defaultSource);
  }
}

function detailOf(p, active) {
  if (!active) return "No microphone";
  const ec = isOn(p);
  const ns = nsOn(p);
  if (ec && ns) return "Echo and noise removed · " + active.description;
  if (ec) return "Echo cancelled · " + active.description;
  if (ns) return "Noise suppressed · " + active.description;
  if (p.enabled && !available(p)) return "Echo cancel unavailable · " + active.description;
  if (p.nsEnabled && !nsAvailable(p)) return "Noise suppression unavailable · " + active.description;
  return active.description;
}

export function view(p) {
  const active = activeMic(p);
  const mics = p.sources.filter(isPhysical);
  const isActive = (s) => active !== null && s.name === active.name;
  const isHidden = (s) => p.hidden.includes(s.name);
  return {
    showSwitch: !!p.enabled,
    available: available(p),
    on: isOn(p),
    nsShowSwitch: !!p.nsEnabled,
    nsAvailable: nsAvailable(p),
    nsOn: nsOn(p),
    active: active ? active.name : null,
    shown: mics.filter((s) => isActive(s) || !isHidden(s)),
    hiddenMics: mics.filter((s) => !isActive(s) && isHidden(s)),
    detail: detailOf(p, active),
    appDefault: active
      ? active.description + (isOn(p) ? ", echo cancelled" : "") + (nsOn(p) ? ", noise suppressed" : "")
      : "",
  };
}

// The "Cancel speaker echo" switch. Pins before the default changes, so apps
// never hear another mic (021 research R7, 022 research R2).
export function toggle(p) {
  if (!available(p)) return [];
  if (nsOn(p)) {
    if (isOn(p)) {
      // NS reads the mic again; EC stays pinned to it while NS is on (R4).
      const mic = aecInput(p) ?? firstPhysical(p);
      return mic ? [{ pin: p.nsCapture.id, target: mic.name }] : [];
    }
    const mic = activeMic(p);
    if (!mic) return [];
    return [
      { pin: p.capture.id, target: mic.name },
      { pin: p.nsCapture.id, target: p.ecSource },
    ];
  }
  if (isOn(p)) {
    const mic = aecInput(p) ?? firstPhysical(p);
    return mic
      ? [{ setDefault: mic.name }, { unpin: p.capture.id }]
      : [{ unpin: p.capture.id }];
  }
  const mic = activeMic(p);
  if (!mic) return [];
  return [{ pin: p.capture.id, target: mic.name }, { setDefault: p.ecSource }];
}

// The "Suppress background noise" switch (022 research R2, R4).
export function toggleNoise(p) {
  if (!nsAvailable(p)) return [];
  const ec = available(p) ? p.capture : null;
  if (nsOn(p)) {
    if (isOn(p)) return [{ setDefault: p.ecSource }, { unpin: p.nsCapture.id }];
    const mic = activeMic(p) ?? firstPhysical(p);
    const actions = mic ? [{ setDefault: mic.name }] : [];
    actions.push({ unpin: p.nsCapture.id });
    if (ec) actions.push({ unpin: ec.id });
    return actions;
  }
  if (isOn(p)) return [{ pin: p.nsCapture.id, target: p.ecSource }, { setDefault: p.nsSource }];
  const mic = activeMic(p);
  if (!mic) return [];
  const actions = [{ pin: p.nsCapture.id, target: mic.name }];
  // Keeps the unused EC capture off the NS source (R4).
  if (ec) actions.push({ pin: ec.id, target: mic.name });
  actions.push({ setDefault: p.nsSource });
  return actions;
}

// A mic row: re-pin the head stage, or make it the default with no stage.
// [] when that already holds.
export function pick(p, name) {
  const mic = physical(p, name);
  if (!mic) return [];
  const pinned = (c) => c.pin === mic.name && inputOf(p, c)?.name === mic.name;
  switch (head(p)) {
    case "ec":
      return pinned(p.capture) ? [] : [{ pin: p.capture.id, target: mic.name }];
    case "ns": {
      if (pinned(p.nsCapture)) return [];
      const actions = [{ pin: p.nsCapture.id, target: mic.name }];
      if (available(p)) actions.push({ pin: p.capture.id, target: mic.name });
      return actions;
    }
    default:
      return p.defaultSource === mic.name ? [] : [{ setDefault: mic.name }];
  }
}

// An app's pill: target is the node name it is pinned to, or null.
export function appTarget(p, target) {
  if (target == null) return { label: "Default", echoCancelled: isOn(p), noiseSuppressed: nsOn(p) };
  if (target === p.ecSource) {
    return { label: "Echo cancelled", echoCancelled: true, noiseSuppressed: false };
  }
  if (p.nsEnabled && target === p.nsSource) {
    return {
      label: "Noise suppressed",
      echoCancelled: available(p) && nsReadsEc(p),
      noiseSuppressed: true,
    };
  }
  const s = find(p, target);
  return { label: s ? s.description : target, echoCancelled: false, noiseSuppressed: false };
}

// The one pin written without a click (022 research R3): when another tool
// leaves both captures reading each other's source, pin EC to a real mic.
export function repair(p) {
  if (!available(p) || !nsAvailable(p)) return [];
  if (p.nsCapture.from !== p.ecSource || p.capture.from !== p.nsSource) return [];
  const mic = physical(p, p.capture.pin) ?? firstPhysical(p);
  return mic ? [{ pin: p.capture.id, target: mic.name }] : [];
}
