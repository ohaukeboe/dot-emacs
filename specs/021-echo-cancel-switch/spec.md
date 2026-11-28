# Feature Specification: Echo Cancel Switch

**Feature Branch**: `021-echo-cancel-switch`

**Created**: 2026-11-28

**Status**: Draft

**Input**: User description: "Echo cancellation as a switch in the Quickshell Microphone panel (option A of the echo-cancel mocks). The virtual Echo Cancellation Source sits in the rail's Microphone device list next to the real mics, its input follows whatever mic is the default, and when it is itself the default the panel never says which physical mic feeds it. The Microphone list should show only real microphones, and a switch should decide whether apps get the echo-cancelled signal from the mic the user picked."

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Turn echo cancellation on and off (Priority: P1)

Before a call on laptop speakers, the user opens the rail's quick controls, opens
the Microphone row and turns on "Cancel speaker echo". Apps that use the default
microphone now get the mic signal with the speaker sound removed. After the call
the user turns the switch off, and apps get the plain mic signal again. The mic
the user picked stays the same through both changes.

**Why this priority**: This is the whole point of the feature. A single, labelled
switch replaces picking a virtual device whose input is invisible.

**Independent Test**: With one real mic, toggle the switch and check which source
the system default points to and which mic feeds acoustic echo cancellation (AEC).

**Acceptance Scenarios**:

1. **Given** the switch is off and the built-in mic is the default, **When** the
   user turns the switch on, **Then** apps on the default microphone receive the
   echo-cancelled signal taken from the built-in mic.
2. **Given** the switch is on with the built-in mic picked, **When** the user turns
   it off, **Then** the built-in mic is the default microphone and nothing pins
   AEC to it any more.
3. **Given** the switch is on, **When** the user looks at the Microphone row in
   quick controls without opening it, **Then** its status line reads
   "Echo cancelled · Built-in Audio Analog Stereo".
4. **Given** the switch is off, **When** the user looks at the Microphone row,
   **Then** its status line shows only the mic name, as it does today.

---

### User Story 2 - Pick which mic is used, with or without echo cancellation (Priority: P1)

The user plugs in a USB headset and picks it in the Microphone list. Whatever the
switch state, the headset is now the mic in use. With the switch on, AEC takes
its input from the headset; with it off, the headset is the default directly.
The list contains only real microphones, so the user never has to work out what
the echo-cancelled device is reading from.

**Why this priority**: Without this, the switch from story 1 cannot say which mic
it cleans, and that is the confusion the feature removes.

**Independent Test**: With two real mics, pick each in turn with the switch on and
off, and check the active row and the actual capture device each time.

**Acceptance Scenarios**:

1. **Given** two real mics and the switch on, **When** the user picks the headset,
   **Then** AEC takes its input from the headset, the headset row is marked
   active, and the status line names the headset.
2. **Given** two real mics and the switch off, **When** the user picks the headset,
   **Then** the headset becomes the default microphone.
3. **Given** echo cancellation is enabled on the machine, **When** the user opens
   the Microphone list, **Then** the Echo Cancellation Source does not appear as
   a row, either in the main list or behind "Hidden".

---

### User Story 3 - See what each recording app gets (Priority: P2)

During a call the user opens the Microphone list and looks under "Recording". An
app that follows the default says that it gets the echo-cancelled signal; an app
pinned to a specific mic says it gets that mic raw. The app's device picker lists
"Default" with a detail line that names the mic and says "echo cancelled" when
the switch is on.

**Why this priority**: It tells the user whether the person on the call hears the
speakers. It builds on stories 1 and 2 and is not needed for them to work.

**Independent Test**: Start one app on the default and one pinned to a real mic,
turn the switch on, and read both app rows and the picker.

**Acceptance Scenarios**:

1. **Given** the switch is on and Firefox records from the default, **When** the
   user opens the Microphone list, **Then** Firefox's row says it gets the
   built-in mic echo cancelled.
2. **Given** the switch is on and an app is pinned to the headset, **When** the
   user opens the list, **Then** that app's row names the headset, with no
   "echo cancelled" marker.
3. **Given** the switch is on, **When** the user opens an app's device picker,
   **Then** the "Default" entry's detail reads
   "Built-in Audio Analog Stereo, echo cancelled", and the Echo Cancellation
   Source is not offered as a separate entry.

---

### User Story 4 - Volume and mute act on the picked mic (Priority: P2)

The user drags the Microphone volume slider or taps mute. These act on the picked
physical mic, so they behave the same with the switch on or off, and turning the
switch on never resets a mute or a level the user set.

**Why this priority**: Today the slider follows the default source, which with
echo cancellation on is the virtual device. A mute that silently stops working
after a switch change would be a privacy problem during calls.

**Independent Test**: Mute with the switch off, turn the switch on, and check that
apps on the default still receive silence.

**Acceptance Scenarios**:

1. **Given** the mic is muted and the switch is off, **When** the user turns the
   switch on, **Then** the mic stays muted and the Microphone row still shows
   "Muted".
2. **Given** the switch is on, **When** the user moves the volume slider, **Then**
   the picked mic's level changes and the slider shows that level.

---

### User Story 5 - Machines without echo cancellation (Priority: P3)

On a machine where echo cancellation is not enabled in its configuration, the
Microphone list looks and behaves as it does today, with no switch.

**Why this priority**: Two of three machines may not enable it. The panel must not
offer a control that does nothing.

**Independent Test**: Build a machine with echo cancellation disabled and open the
Microphone list.

**Acceptance Scenarios**:

1. **Given** echo cancellation is disabled for the machine, **When** the user opens
   the Microphone list, **Then** no echo cancel switch appears, and the list and
   status line match today's behaviour.

---

### Edge Cases

- **Picked mic disappears while the switch is on** (headset unplugged, Bluetooth
  drops). AEC must move to another real mic rather than read from itself or from
  nothing. The list and status line then name the mic now in use.
- **The last real mic disappears.** The switch stays in its position but the
  Microphone row reports that no microphone is available. Echo cancellation
  resumes on the next mic that appears.
- **Another tool changes the default** (pavucontrol, `wpctl set-default`, a call
  app). The panel shows the actual state: a real mic as the default shows as
  switch off with that mic active. The echo-cancelled source as the default
  shows as switch on, with the mic AEC is actually reading from as active.
- **The echo-cancelled source is the default but nothing pins its input.** This
  happens on first login after the feature lands, or after another tool chose it.
  The panel pins AEC to the real mic it is currently reading from. If that cannot
  be found, it pins the system's preferred real mic and shows that mic.
- **A hidden mic is picked while the switch is on.** It stays visible in the list
  while it is in use, as the current default does today.
- **An app was pinned to the Echo Cancellation Source before this change.** Its
  row shows "Echo cancelled" as its target, and picking any entry in its picker
  replaces that pin as usual.
- **The echo-cancel module is configured but not running** (PipeWire restarted,
  module failed). The switch is shown disabled with a status line saying echo
  cancellation is unavailable, and mic picks set the default directly.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: The Microphone list MUST list only physical (non-virtual) input
  devices. The Echo Cancellation Source MUST NOT appear in the device list, the
  hidden list, or any app's device picker.
- **FR-002**: When echo cancellation is enabled for the machine, the Microphone
  list MUST show a "Cancel speaker echo" switch row directly under the volume
  slider, with a one-line explanation that it removes speaker sound from the mic.
- **FR-003**: Turning the switch on MUST make the Echo Cancellation Source the
  default microphone and MUST make AEC read from the mic that was active just
  before.
- **FR-004**: Turning the switch off MUST make the mic AEC was reading from the
  default microphone, and MUST remove the pin that tied AEC to it.
- **FR-005**: Picking a mic in the list MUST make it the mic in use. With the
  switch on that means AEC reads from it; with the switch off it becomes the
  default microphone.
- **FR-006**: The switch position and the active mic MUST be derived from the
  live audio state (which source is the default and what AEC reads from). The
  feature MUST NOT keep its own stored copy of either, so changes made by other
  tools show up correctly.
- **FR-007**: The Microphone row's status line MUST read
  "Echo cancelled · <mic name>" when the switch is on (marker first, so a
  long mic name elides instead of the marker), the mic name alone when
  it is off, and "Muted" when muted (unchanged).
- **FR-008**: The volume slider and the mute control MUST act on the picked
  physical mic whatever the switch position.
- **FR-009**: Each app row under "Recording" MUST state whether the app gets the
  echo-cancelled signal (following the default with the switch on) or a named
  raw mic.
- **FR-010**: In an app's device picker, the "Default" entry's detail MUST name
  the mic in use and add ", echo cancelled" when the switch is on.
- **FR-011**: If the mic AEC reads from disappears while the switch is on, the
  panel MUST pin AEC to another available real mic and show it as active
  (see Edge Cases).
- **FR-012**: When echo cancellation is disabled for the machine, the switch
  MUST NOT appear and the Microphone list MUST behave as it does today.
- **FR-013**: The decisions in FR-001 to FR-011 (which mics are listed, which is
  active, the switch position, the status and detail text, and what a click
  changes) MUST be made in one place that runs, and is checked, as part of the
  default build gate without a running desktop.

### Key Entities

- **Physical mic**: A real input device (built-in array, USB or Bluetooth headset).
  It has a name, a description, a hidden flag, a volume and a mute state.
- **Echo Cancellation Source**: The virtual source that the echo-cancel module
  presents to apps. It is never shown as a device.
- **AEC input**: The physical mic that AEC reads from. It follows the default
  source unless pinned. This feature pins it so that it never resolves to the
  Echo Cancellation Source itself.
- **Recording app**: An app stream capturing audio. It follows the default
  microphone, or is pinned to one device.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: With echo cancellation on, the user can tell which physical mic is
  in use from the closed Microphone row alone, with zero extra clicks.
- **SC-002**: Turning echo cancellation on or off takes one click from the open
  Microphone list, and the mic in use is the same before and after.
- **SC-003**: Across every combination of 1 to 3 real mics, switch on/off, and
  an externally set default, the panel never shows a state where AEC reads from
  the Echo Cancellation Source itself.
- **SC-004**: Every decision listed in FR-013 is covered by a check that fails
  the default build gate when it breaks, and the gate stays fast (under a few
  seconds of added time).
- **SC-005**: On a machine without echo cancellation, the Microphone list is
  visually identical to today's.

## Assumptions

- The test seam is agreed with the user: one pure module beside the existing
  display layout module. It maps the audio picture to what the panel shows and
  what a click changes, and gets a build-time test like the display layout test.
  The QML stays thin and is checked on screen with the `verify-quickshell` skill.
- AEC's input can be pinned per stream the same way the panel already pins app
  streams to a device. No new system service is needed.
- The echo-cancel module's source and capture stream get fixed, configured node
  names so the panel can recognise them. Whether echo cancellation is enabled for
  the machine reaches the panel through its generated configuration, not by
  guessing from node names.
- The reference signal is unchanged: AEC keeps cancelling the monitor of the
  current default output. The output panel is untouched.
- Out of scope: per-app choice of echo cancellation (mock D), noise suppression,
  tuning AEC parameters, and any change to the output panel.
- `GLOSSARY.md` describes the **echo-cancel pair** and **reference signal** in
  terms of a virtual sink that apps play to. The configuration uses monitor mode
  instead. Planning should correct those entries (constitution Principle IV),
  and should add **AEC input** as a glossary term.
