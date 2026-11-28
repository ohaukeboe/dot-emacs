// The Microphone list's rules with echo cancellation as a switch
// (specs/021-echo-cancel-switch, contracts/audio-input.md). Pure: it takes
// the audio picture Rail.qml gathers and returns what to draw and which
// actions a click runs, and touches neither QML nor PipeWire. Tested at
// build time by audioInput.test.mjs (mango-audio-input-test).
//
// Picture: { enabled, ecSource, sources: [{ name, description, virtual }],
//            hidden: [name], defaultSource, capture: { id, pin, from } | null }
// Action:  { setDefault: name } | { pin: id, target: name } | { unpin: id }

const isPhysical = (s) => !s.virtual;

function find(p, name) {
  return name == null ? null : p.sources.find((s) => s.name === name) ?? null;
}

function physical(p, name) {
  const s = find(p, name);
  return s && isPhysical(s) ? s : null;
}

// Echo cancellation is configured, its source exists and its capture stream
// is there to pin.
function available(p) {
  return !!p.enabled && find(p, p.ecSource) !== null && p.capture != null;
}

function isOn(p) {
  return available(p) && p.defaultSource === p.ecSource;
}

// The physical mic AEC reads from: what the capture stream is linked to,
// else what it is pinned to, if that mic is present (research R3, R4).
function aecInput(p) {
  if (!p.capture) return null;
  return physical(p, p.capture.from) ?? physical(p, p.capture.pin);
}

function activeMic(p) {
  return isOn(p) ? aecInput(p) : physical(p, p.defaultSource);
}

function detailOf(p, active) {
  if (!active) return "No microphone";
  if (isOn(p)) return "Echo cancelled · " + active.description;
  if (p.enabled && !available(p)) return "Echo cancel unavailable · " + active.description;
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
    active: active ? active.name : null,
    shown: mics.filter((s) => isActive(s) || !isHidden(s)),
    hiddenMics: mics.filter((s) => !isActive(s) && isHidden(s)),
    detail: detailOf(p, active),
    appDefault: active ? active.description + (isOn(p) ? ", echo cancelled" : "") : "",
  };
}

// The "Cancel speaker echo" switch. On: pin first, then switch the default,
// so apps never hear another mic. Off: the reverse (research R7).
export function toggle(p) {
  if (!available(p)) return [];
  if (isOn(p)) {
    const mic = aecInput(p) ?? p.sources.find(isPhysical) ?? null;
    return mic
      ? [{ setDefault: mic.name }, { unpin: p.capture.id }]
      : [{ unpin: p.capture.id }];
  }
  const mic = activeMic(p);
  if (!mic) return [];
  return [{ pin: p.capture.id, target: mic.name }, { setDefault: p.ecSource }];
}

// A mic row. On: re-pin AEC's input. Off or unavailable: make it the default.
// [] when that already holds.
export function pick(p, name) {
  const mic = physical(p, name);
  if (!mic) return [];
  if (isOn(p)) {
    return p.capture.pin === mic.name && aecInput(p)?.name === mic.name
      ? []
      : [{ pin: p.capture.id, target: mic.name }];
  }
  return p.defaultSource === mic.name ? [] : [{ setDefault: mic.name }];
}

// An app's pill: target is the node name it is pinned to, or null.
export function appTarget(p, target) {
  if (target == null) return { label: "Default", echoCancelled: isOn(p) };
  if (target === p.ecSource) return { label: "Echo cancelled", echoCancelled: true };
  const s = find(p, target);
  return { label: s ? s.description : target, echoCancelled: false };
}
