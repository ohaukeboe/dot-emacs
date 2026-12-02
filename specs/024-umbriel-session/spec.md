# Feature Specification: Umbriel Session with the Quickshell Rail

**Feature Branch**: `024-umbriel-session`

**Created**: 2026-12-02

**Status**: Draft

**Input**: User description: "I want to try out noctalia wm
https://docs.noctalia.dev/umbriel/installation/. Add it to my config and make it
use the quickshell setup I already have. Enable it only on 'laptop' for now"

## Context

"Noctalia wm" is **Umbriel**, the Wayland compositor from the Noctalia project
(scrolling, dwindle, master and stacking layouts, per-output workspaces, a local
IPC with full-snapshot event subscriptions). Noctalia itself is a separate
desktop shell; this feature does **not** use it. The shell in the Umbriel
session is the user's own Quickshell setup: the rail, its popups, the
notifications, the OSD, the picker and the lock screen that the Mango session
uses today (`modules/mango/quickshell/`).

Umbriel and its screen-sharing portal are packaged in nixpkgs, and nixpkgs has a
NixOS option set for it, so no outside source is needed (specs/010-mango-wm-session
FR-009: prefer nixpkgs).

## Clarifications

### Session 2026-12-02

- Q: Which Mango-bound parts of the rail should work in Umbriel? → A: All of
  them: the workspaces island, the layout glyph, the window rows in the
  picker's sources layout and the cursor position are ported to Umbriel, for
  close to Mango parity.
- Planning (research R7, R11): a key-opened popup uses Umbriel's focused
  screen, since Umbriel has no pointer query; display setups apply in
  Umbriel unchanged, and only duplicating a display stays Mango-only.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Log in to an Umbriel session on the laptop (Priority: P1)

On `laptop` the user picks Umbriel at the existing login screen (the Mango
module's greeter) and lands in a working Umbriel desktop. They can open a
terminal and the launcher by keyboard, tile and move windows, switch
workspaces, lock the screen and log out back to the login screen. Mango stays
the preselected session, so trying Umbriel never costs them their daily
desktop.

**Why this priority**: Without a session that starts and can launch programs,
nothing else in this feature has value.

**Independent Test**: Deploy `laptop`, choose Umbriel at the greeter, open a
terminal and the launcher by keyboard, tile two windows, switch workspace, lock
and unlock, log out.

**Acceptance Scenarios**:

1. **Given** `laptop` is deployed, **When** the user reaches the greeter,
   **Then** Umbriel is listed as a session next to Mango, and Mango is still
   preselected.
2. **Given** the user logged in to Umbriel, **When** they press the terminal
   and launcher shortcuts, **Then** a terminal and the Quickshell launcher open.
3. **Given** an Umbriel session, **When** the user locks the screen, **Then**
   the same Quickshell lock screen as in Mango covers every screen and unlocks
   with their password.
4. **Given** an Umbriel session, **When** the user logs out, **Then** they
   return to the greeter without a reboot, and a following Mango login works as
   before.

---

### User Story 2 - The rail and its popups run in Umbriel (Priority: P1)

In Umbriel the user sees the same rail as in Mango along the top of each
screen, in the same look, with its clock, status capsule and popups (quick
controls, calendar, usage, displays card, launcher, picker), notification
popups and the OSD for volume, brightness and keyboard backlight. The media,
volume, brightness and screenshot keys behave as in Mango.

**Why this priority**: The user asked for Umbriel to use the Quickshell setup
they already have; an Umbriel session with a different or missing shell is not
the feature.

**Independent Test**: In an Umbriel session, open each rail popup, trigger a
notification, press the volume and brightness keys, and compare with the same
actions in Mango.

**Acceptance Scenarios**:

1. **Given** an Umbriel session, **When** it starts, **Then** the rail appears
   on every screen without the user starting anything, and no Noctalia shell
   runs.
2. **Given** an Umbriel session, **When** an application sends a notification,
   **Then** it shows as the rail's notification popup, not from another
   notification daemon.
3. **Given** an Umbriel session, **When** the user presses a volume or
   brightness key, **Then** the level changes and the rail's OSD shows it.
4. **Given** an Umbriel session, **When** the user looks at the rail's
   workspaces island, **Then** it shows Umbriel's workspaces for that screen
   with the active one marked, follows changes without delay, and a click
   switches to the clicked workspace.
5. **Given** an Umbriel session, **When** the layout of the shown workspace
   changes, **Then** the rail's layout glyph shows Umbriel's current layout,
   and a click on it cycles the layout as it does in Mango.
6. **Given** the picker's sources layout in Umbriel (screen sharing), **When**
   it lists windows, **Then** each row shows the window's application and
   workspace, read from Umbriel.
7. **Given** an Umbriel session, **When** a popup is opened by a key,
   **Then** it opens on the focused screen. (Amended during planning:
   Umbriel reports the focused screen, not the pointer's; research R7.)

---

### User Story 3 - Daily essentials carry over (Priority: P2)

Inside Umbriel the user keeps what the Mango session gives them: idle blanking
and lock before sleep, clipboard history and persistence, the polkit agent, the
network applet, the secret store, the keyboard layout and touchpad behaviour,
screenshots, and screen sharing in the browser.

**Why this priority**: Needed to use Umbriel for more than a short look, but
the session is already worth trying without each of them.

**Independent Test**: In Umbriel, copy text and pick it from clipboard history,
take a region screenshot, share a screen in the browser, suspend and resume to
a locked screen, run a command that needs polkit.

**Acceptance Scenarios**:

1. **Given** an Umbriel session, **When** the machine suspends, **Then** it
   resumes to the lock screen.
2. **Given** an Umbriel session, **When** a browser asks to share a screen or
   window, **Then** a picker offers the screens and windows and the share
   works.
3. **Given** an Umbriel session, **When** the user takes a screenshot with the
   Mango shortcut, **Then** it is captured as in Mango.

---

### Edge Cases

- Mango and Umbriel use the same Quickshell configuration; logging out of one
  and into the other must not leave the first session's rail, services or
  environment running in the second.
- The rail's compositor-bound parts read Umbriel in an Umbriel session and
  Mango in a Mango session; when the compositor's state source is briefly
  unavailable (reload, restart) they must fail quietly and recover: no error
  popups, no frozen rail, no busy loop.
- Umbriel's workspaces are dynamic and per output, unlike Mango's fixed tags;
  the workspaces island must cope with workspaces appearing and disappearing.
- Umbriel layouts with no glyph in the rail yet must show a neutral fallback,
  not an empty or broken glyph.
- Umbriel reloads its configuration on save and keeps the last working one when
  a reload fails; a broken generated configuration must instead be caught when
  the system is built.
- Umbriel is young and its configuration format may change between releases; a
  nixpkgs update that breaks the configuration must fail the build, not the
  login.
- External displays: with no Umbriel display setup, a docked laptop must still
  show every connected screen with a rail.
- Every other machine (`desktop`, `dig-laptop`, `work-laptop`, …) must
  build unchanged.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: The configuration MUST offer Umbriel as an optional session that
  is off by default and enabled only on `laptop`.
- **FR-002**: On `laptop`, Umbriel MUST be selectable at the existing greeter,
  with Mango remaining the preselected session.
- **FR-003**: Umbriel and its screen-sharing portal MUST come from nixpkgs.
- **FR-004**: The Umbriel session MUST start the user's existing Quickshell rail
  configuration, built from the same source as Mango's, not a copy of it and
  not the Noctalia shell.
- **FR-005**: The rail's compositor-neutral parts MUST work in Umbriel as in
  Mango: clock, status capsule, quick controls, calendar, usage, launcher,
  picker, notifications, OSD and lock screen.
- **FR-006**: The rail's compositor-bound parts MUST work in Umbriel from
  Umbriel's own state: the workspaces island (show, follow, switch), the
  layout glyph (show, cycle), the window rows of the picker's sources layout,
  and the screen a key-opened popup lands on.
- **FR-013**: The rail MUST pick the compositor it talks to from the session it
  runs in, and its behaviour in Mango MUST stay as it is today.
- **FR-014**: A compositor-bound part whose source is unavailable MUST fail
  quietly: no error popup, no stalled rail, no restart loop.
- **FR-007**: Umbriel's keyboard shortcuts MUST cover the Mango shortcuts that
  drive the shell and session (terminal, launcher, lock, power menu, picker,
  clipboard, screenshot, media/volume/brightness keys) with the same chords.
  Window and workspace shortcuts MUST use the same chords where Umbriel has an
  equivalent action.
- **FR-008**: Idle blanking, lock before sleep, clipboard history and
  persistence, the polkit agent, the network applet and the secret store MUST
  run in the Umbriel session and stop when it ends.
- **FR-009**: Keyboard layout and touchpad behaviour MUST match the Mango
  session.
- **FR-010**: The Umbriel configuration MUST be generated from the system
  configuration and MUST be checked for validity when the system is built.
- **FR-011**: Enabling Umbriel MUST NOT change the Mango session's behaviour on
  `laptop`, and MUST NOT change any other machine.
- **FR-012**: Disabling Umbriel MUST remove the session, its packages and its
  configuration completely.

### Key Entities

- **Umbriel session**: a session in the glossary sense, offered by the greeter
  next to Mango and COSMIC.
- **Rail configuration**: the one Quickshell configuration shared by the Mango
  and Umbriel sessions.
- **Compositor-bound rail part**: a rail feature that reads or drives the
  compositor directly (workspaces island, layout glyph, picker sources, displays
  card commits, cursor position).

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: From the greeter, the user reaches a usable Umbriel desktop with
  the rail on every screen in under 10 seconds, with no manual step.
- **SC-002**: Every rail popup, notification and OSD listed in FR-005 opens in
  Umbriel; 0 of them show an error.
- **SC-007**: The workspaces island and layout glyph reflect a workspace or
  layout change in Umbriel within 1 second, on every screen.
- **SC-003**: Every shortcut listed in FR-007 does in Umbriel what it does in
  Mango, checked one by one.
- **SC-004**: After an Umbriel session and a logout, a Mango login behaves
  exactly as before this feature.
- **SC-005**: On every machine other than `laptop`, only the shared rail's
  configuration changes, and the rail behaves there as before; every other
  part of their systems is the same as before the change. (Amended during
  implementation: the rail is shared, so its port touches every Mango
  machine.)
- **SC-006**: A mistake in the generated Umbriel configuration fails the build
  of `laptop`, never the login.

## Assumptions

- "Noctalia wm" means Umbriel; the Noctalia desktop shell is out of scope.
- Umbriel is a trial session next to Mango, not a replacement; COSMIC stays
  selectable as today.
- The nixpkgs Umbriel package (unstable snapshot) is new enough; no flake input
  or third-party binary cache is added.
- Display setups (`modules.mango.displays.setups`) apply in Umbriel as they
  are, through the same tool that applies them in Mango, and the rail's
  displays card works there. Duplicating a display
  (specs/020-duplicate-display) stays Mango-only and is not offered in
  Umbriel. Displays that match no setup get Umbriel's default placement.
  (Amended during planning, research R11.)
- Window and workspace behaviour follows Umbriel's own model (per-output,
  dynamic workspaces, its layouts) rather than imitating Mango's tags.
- The colour palette and fonts used by Mango apply to Umbriel's own decorations
  (borders, gaps) where Umbriel exposes them.

## Dependencies

- The Mango module's greeter and Quickshell build (`modules/mango`); Umbriel
  depends on their declared options, not their internals (constitution V).
- nixpkgs `umbriel`, `xdg-desktop-portal-umbriel` and the NixOS
  `programs.umbriel` options.
