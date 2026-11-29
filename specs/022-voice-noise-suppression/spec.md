# Feature Specification: Voice Noise Suppression

**Feature Branch**: `022-voice-noise-suppression`

**Created**: 2026-11-28

**Status**: Draft

**Input**: User description: "5 and 6" — recommendations 5 and 6 of
`docs/aec-gaming-research.md`: (5) replace the echo canceller's built-in noise
suppression with a better, dedicated noise suppressor that runs after echo
cancellation; (6) clean up the echo-cancel settings so that only settings that
take effect can be stated, keep automatic gain control off, and never allow the
mobile echo canceller.

## Clarifications

### Session 2026-11-28

- Q: Does noise suppression work with echo cancellation off (headphones), or
  only as part of echo cancellation? → A: Two independent switches; suppression
  also works on the raw mic with echo cancellation off.
- Q: Which suppressor: DeepFilterNet, RNNoise, or a per-machine choice? → A:
  RNNoise, whose voice gate also mutes leftover game sound between words.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Clean voice while gaming (Priority: P1)

The user plays a game with voice chat. Keyboard clicks, mouse clicks and fan
noise are removed from the voice the other players hear. The voice itself
sounds natural, without the "underwater" artefacts of an over-aggressive
suppressor. The user turns this on or off with one labelled switch in the
rail's Microphone list.

**Why this priority**: It is the only part of this feature the other players
can hear. The research found the echo canceller's own suppressor is fixed at
its most aggressive level and cannot be turned down.

**Independent Test**: Record a few seconds of speech with typing in the
background, once with the switch on and once off, and compare the recordings.

**Acceptance Scenarios**:

1. **Given** the switch is on, **When** the user speaks while typing, **Then**
   apps on the default microphone receive the voice with the typing removed or
   clearly reduced.
2. **Given** the switch is off, **When** the user speaks while typing, **Then**
   apps receive the signal without the dedicated suppressor.
3. **Given** the switch is on, **When** the user is silent and only the game is
   heard through speakers, **Then** less leftover game sound reaches apps than
   with the switch off.
4. **Given** the switch is on, **When** the user looks at the closed Microphone
   row, **Then** the status line says noise suppression is on, next to what it
   says today.

---

### User Story 2 - Noise suppression and echo cancellation work together (Priority: P1)

The user games on headphones with echo cancellation off, or on speakers with it
on. In both cases at most one noise suppressor runs on the voice, and when echo
cancellation is on, the suppressor runs after it, never before.

**Why this priority**: Two suppressors in a row degrade the voice, and a
suppressor before the echo canceller breaks echo cancellation. Getting the
order wrong makes the feature worse than nothing.

**Independent Test**: For each combination of the two switches, inspect which
processing stages the default microphone passes through, in which order.

**Acceptance Scenarios**:

1. **Given** both switches are on, **When** an app records from the default
   microphone, **Then** the signal passes echo cancellation first and the
   dedicated suppressor second, and the echo canceller's own suppressor is off.
2. **Given** echo cancellation is off (headphones) and suppression is on,
   **When** an app records from the default microphone, **Then** it receives
   the picked mic's signal cleaned by the suppressor, with no echo
   cancellation.
3. **Given** echo cancellation is on and suppression is off, **When** an app
   records from the default microphone, **Then** it receives the echo-cancelled
   signal with no noise suppression at all.
4. **Given** either switch position, **When** the user changes the other
   switch, **Then** the mic in use, its volume and its mute state stay the same.
5. **Given** the user picks another mic, **When** suppression is on, **Then**
   the suppressor now cleans the newly picked mic.

---

### User Story 3 - Echo-cancel settings say only what takes effect (Priority: P2)

Someone reading the machine configuration sees only echo-cancel settings that
the installed echo canceller actually reads. Writing a setting it ignores, or a
setting that would silently swap in the much weaker mobile echo canceller,
fails the build with a message saying why.

**Why this priority**: It does not change what anyone hears today, but the
current configuration states a setting that does nothing, which misled the
earlier tuning. Constitution Principle I asks for such mistakes to fail at
evaluation.

**Independent Test**: Build a configuration that sets an ignored setting, and
one that enables mobile mode, and check both fail with a readable message.

**Acceptance Scenarios**:

1. **Given** the current configuration, **When** it is built, **Then** the
   setting the echo canceller ignores ("extended filter") is no longer present.
2. **Given** a configuration that asks for mobile mode, **When** it is built,
   **Then** the build fails and names the file and the fix.
3. **Given** a configuration that asks for automatic gain control, **When** it
   is built, **Then** the build fails, or warns, explaining that it enables two
   gain controllers at once.
4. **Given** the cleaned-up configuration, **When** it is deployed, **Then**
   echo cancellation behaves as before for every setting that took effect.

---

### Edge Cases

- **Suppressor configured but not running.** The suppression switch is shown
  disabled with a status line saying suppression is unavailable, like the echo
  cancel switch in spec 021, and the echo-cancel switch keeps working alone.
- **Echo cancellation not running, suppression on.** Suppression keeps working
  on the raw mic.
- **Machine where the feature is disabled.** No suppression switch appears, and
  the Microphone list matches spec 021's behaviour.
- **An app pinned to a specific raw mic.** It keeps getting that mic raw; its
  row under "Recording" does not claim suppression.
- **An app pinned to the old echo-cancelled source.** It keeps working. Its row
  says what it actually gets.
- **The suppressor cannot start** (plugin missing, wrong sample rate). Apps on
  the default mic still get a usable signal, never silence.
- **Mono suppressor, stereo mic.** The BRIO webcam mic captures in stereo.
  Apps must still receive a voice signal that sounds the same on both sides.
- **Quiet speech and the voice gate.** A gate that mutes non-speech can clip
  the first syllable of quiet speech. The gate's threshold and grace period are
  configured values chosen so normal speech is never cut.
- **Latency.** The suppressor adds a fixed delay of tens of milliseconds to the
  voice. It must not add delay to anything the user hears.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: When the feature is enabled for a machine, the system MUST offer
  a dedicated noise suppressor whose output apps on the default microphone
  receive while it is switched on.
- **FR-002**: When echo cancellation and the suppressor are both on, the voice
  MUST pass echo cancellation before the suppressor.
- **FR-003**: When the dedicated suppressor is enabled for a machine, the echo
  canceller's built-in noise suppression MUST be off, so at most one noise
  suppressor processes the voice at any time.
- **FR-004**: The Microphone list MUST show a labelled noise suppression switch
  with a one-line explanation, next to the "Cancel speaker echo" switch. The two
  switches MUST be independent: all four combinations are valid, and
  suppression works on the raw mic when echo cancellation is off.
- **FR-005**: The switch position MUST be derived from the live audio state,
  with no stored copy, as in spec 021 FR-006.
- **FR-006**: Changing the suppression switch MUST NOT change the mic in use,
  its volume, its mute state, or the echo-cancel switch.
- **FR-007**: The Microphone row's status line, the "Recording" app rows and the
  "Default" entry in app pickers MUST say when suppression applies, following
  the wording pattern of spec 021 FR-007, FR-009 and FR-010.
- **FR-008**: The suppressor MUST be a voice-activity-gated one that also mutes
  non-speech sound between words, so leftover game sound does not reach apps
  while the user is silent (RNNoise; see Clarifications).
- **FR-009**: The echo-cancel settings MUST be limited to the settings the
  installed echo canceller reads: high-pass filter, noise suppression, gain
  control and mobile mode. Any other setting MUST fail the build.
- **FR-010**: Enabling mobile mode MUST fail the build with a message naming the
  file and the fix.
- **FR-011**: Automatic gain control MUST stay off by default, and enabling it
  MUST produce a build warning that explains the double gain controller.
- **FR-012**: The ignored "extended filter" setting MUST be removed from the
  configuration.
- **FR-013**: The decisions in FR-004 to FR-007 (switch position, status and
  detail text, what a click changes) MUST be made in the pure decision module
  from spec 021 and checked by its build-time test.
- **FR-014**: When the feature is disabled for a machine, it MUST contribute
  nothing: no suppressor, no switch, and the echo canceller's own suppression
  as configured before.

### Key Entities

- **Noise suppressor**: A processing stage that removes background noise from
  the voice and presents the cleaned voice to apps as a microphone. It has an
  on/off state and a strength.
- **Echo-cancel settings**: The four settings the echo canceller reads, with
  their allowed values.
- **Voice chain**: The ordered stages between the physical mic and an app on the
  default microphone: physical mic, optional echo cancellation, optional noise
  suppression.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: In a side-by-side recording of speech with typing, the listener
  picks the suppressed recording as cleaner in at least 4 of 5 trials.
- **SC-002**: With the suppressor on, the voice delay heard by the other side
  grows by no more than 40 ms.
- **SC-003**: Turning suppression on or off takes one click from the open
  Microphone list, and the mic in use is the same before and after.
- **SC-004**: Across every combination of the two switches, the voice never
  passes more than one noise suppressor, and never a suppressor before echo
  cancellation.
- **SC-005**: Every misconfiguration named in FR-009 to FR-011 is caught by the
  default build gate, without a running desktop.
- **SC-006**: On a machine with the feature disabled, the Microphone list is
  visually identical to spec 021's.

## Assumptions

- Builds on spec 021: the decision module, the Microphone list and the pinned
  AEC input exist and are reused. This feature extends them instead of adding a
  second panel.
- The suppressor's strength is a fixed, configured value per machine, not a
  slider. A light-to-medium setting is the default, so the voice stays natural.
- The game, voice chat and their own processing settings are out of scope. The
  research's advice to turn off in-app echo cancellation, noise suppression and
  gain control is user guidance, not configuration.
- Only the voice chain changes. Playback, the reference signal and the output
  panel are untouched.
- Out of scope: tuning the echo canceller itself, which needs a patched audio
  server (research, "Not possible without patching"); a suppressor in front of
  the echo canceller; per-app suppression.
- `GLOSSARY.md` already defines **noise suppression**; planning should add
  **voice chain** if the term is used in code or docs.
