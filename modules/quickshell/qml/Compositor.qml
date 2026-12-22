pragma Singleton
pragma ComponentBehavior: Bound

// The one place the rail talks to the compositor (specs/024-umbriel-session,
// contracts/compositor.md): Mango through mmsg, Umbriel through its CLI.
// A compositor that does not answer leaves the last state and calls back
// with "" or {}: no popup, no stalled rail (FR-014). The
// rest of the rail reads workspaces and asks for actions here, and never
// runs mmsg or umbriel itself. Parsing is in compositor.mjs.
//
// kind is fixed at start from RAIL_COMPOSITOR, which the Quickshell unit's
// start wrapper sets from rail-compositor; unset or unknown reads as mango.
import QtQuick
import Quickshell
import Quickshell.Io
import "compositor.mjs" as Comp

Singleton {
  id: comp

  readonly property string kind: Quickshell.env("RAIL_COMPOSITOR") === "umbriel" ? "umbriel" : "mango"
  // Duplicating a display (specs/020) relies on Mango's focus rules.
  readonly property bool canDuplicate: kind === "mango"

  // Output name to [Workspace] in index order (compositor.mjs).
  property var workspaces: ({})
  property bool connected: false
  // Umbriel only: the focused output and workspace id to label.
  property string focusedOutput: ""
  property var workspaceIds: ({})

  function switchTo(output, index) {
    if (kind === "umbriel")
      Quickshell.execDetached([Config.umbriel, "msg", "workspace-switch", "--index", String(index), "--output", output]);
    else
      Quickshell.execDetached([Config.mmsg, "dispatch", "viewcrossmon," + index + "," + output]);
  }

  // Add or remove the tag from the view. toggleview has no crossmon form, so
  // focus the monitor first; sh keeps the two dispatches in order.
  function toggleView(output, index) {
    if (kind !== "mango") return;
    Quickshell.execDetached(["sh", "-c", '"$0" dispatch "focusmon,$1" && "$0" dispatch "toggleview,$2"',
      Config.mmsg, output, String(index)]);
  }

  // Steps the output's layout cycle (the rail's layout glyph, Super+N).
  // Umbriel's layout action works on the focused output, so show that
  // output's active workspace first, which focuses it (research R6, C2).
  function nextLayout(output) {
    if (kind !== "umbriel") {
      Quickshell.execDetached([Config.mangoLayout, "next", output]);
      return;
    }
    const active = (workspaces[output] ?? []).find(w => w.active);
    Quickshell.execDetached(["sh", "-c",
      '[ -z "$2" ] || "$0" msg workspace-switch --index "$2" --output "$1"; "$0" msg workspace-set-layout toggle master scrolling dwindle',
      Config.umbriel, output, active ? String(active.index) : ""]);
  }

  // The screen a popup opened by a key lands on: the pointer's monitor.
  // "" (unknown) shows it on every screen.
  // Umbriel has no pointer query: its focused output, which is where a key
  // press goes (research R7).
  property var outputCallback: null
  function queryOutput(callback) {
    if (kind === "umbriel") {
      callback(focusedOutput);
      return;
    }
    outputCallback = callback;
    cursorQuery.running = true;
  }

  // The windows for the picker's sources layout: id to { appId, place }.
  property var windowsCallback: null
  function queryWindows(callback) {
    windowsCallback = callback;
    if (kind === "umbriel") windowsQuery.running = true;
    else clientsQuery.running = true;
  }

  // Umbriel only: each display's own settings for the displays card
  // (compositor.mjs umbrielDisplays); {} when Umbriel does not answer.
  // A call while one runs is answered by a fresh read.
  property var displaysCallback: null
  property bool displaysAgain: false
  function readDisplays(callback) {
    displaysCallback = callback;
    if (displaysQuery.running) displaysAgain = true;
    else displaysQuery.running = true;
  }

  // Umbriel only: changes { section, field, value } as runtime overrides,
  // which last until Umbriel exits. Calls back with the exit code: not 0
  // when Umbriel refused any of them. Each one that changes output state
  // makes Umbriel apply every output from its config, which drops the modes
  // and positions set through wlr-randr: the caller applies those after.
  property var settingsCallback: null
  function setDisplays(changes, callback) {
    settingsCallback = callback;
    settingsSet.command = ["sh", "-c",
      'u=$0; s=0; while [ $# -gt 0 ]; do "$u" config set "$1" "$2" || s=1; shift 2; done; exit $s',
      Config.umbriel].concat(Comp.umbrielSetArgs(changes));
    settingsSet.running = true;
  }

  // `mmsg watch all-tags` prints one full snapshot per line: one at start,
  // then one per change. The stream restarts when it ends, e.g. when Mango
  // reloads.
  Process {
    id: tagWatch
    command: [Config.mmsg, "watch", "all-tags"]
    running: comp.kind === "mango"
    stdout: SplitParser {
      onRead: (line) => {
        const next = Comp.mangoTags(line);
        if (next === null) return;
        comp.workspaces = next;
        comp.connected = true;
      }
    }
    onExited: {
      comp.connected = false;
      restart.start();
    }
  }

  // Umbriel: one stream of full snapshots, the current state first, then
  // one per change (at most every 16 ms). Restarts when it ends, e.g. while
  // Umbriel is not up yet.
  Process {
    id: umbrielWatch
    command: [Config.umbriel, "subscribe", "workspaces,outputs"]
    running: comp.kind === "umbriel"
    stdout: SplitParser {
      onRead: (line) => {
        const state = { workspaces: comp.workspaces, focusedOutput: comp.focusedOutput, ids: comp.workspaceIds };
        const next = Comp.umbrielEvent(line, state);
        if (next === state) return;
        comp.workspaces = next.workspaces;
        comp.focusedOutput = next.focusedOutput;
        comp.workspaceIds = next.ids;
        comp.connected = true;
      }
    }
    onExited: {
      comp.connected = false;
      restart.start();
    }
  }

  Timer {
    id: restart
    interval: 1000
    onTriggered: {
      if (comp.kind === "umbriel") umbrielWatch.running = true;
      else tagWatch.running = true;
    }
  }

  Process {
    id: windowsQuery
    command: [Config.umbriel, "windows", "--json"]
    stdout: StdioCollector {
      onStreamFinished: {
        const callback = comp.windowsCallback;
        comp.windowsCallback = null;
        if (callback) callback(Comp.umbrielWindows(this.text, { ids: comp.workspaceIds }));
      }
    }
  }

  // One JSON document per line; config get fails while no output section
  // exists, which leaves its line out.
  Process {
    id: displaysQuery
    command: ["sh", "-c", '"$0" outputs --json; echo; "$0" color --json; echo; "$0" config get --json output; echo',
      Config.umbriel]
    stdout: StdioCollector {
      onStreamFinished: {
        if (comp.displaysAgain) {
          comp.displaysAgain = false;
          Qt.callLater(() => displaysQuery.running = true);
          return;
        }
        const callback = comp.displaysCallback;
        comp.displaysCallback = null;
        if (callback) callback(Comp.umbrielDisplays(this.text));
      }
    }
  }

  Process {
    id: settingsSet
    onExited: (code) => {
      const callback = comp.settingsCallback;
      comp.settingsCallback = null;
      if (callback) callback(code);
    }
  }

  Process {
    id: cursorQuery
    command: [Config.mmsg, "get", "cursorpos"]
    stdout: StdioCollector {
      onStreamFinished: {
        let monitor = "";
        try {
          monitor = JSON.parse(this.text).monitor || "";
        } catch (e) {}
        const callback = comp.outputCallback;
        comp.outputCallback = null;
        if (callback) callback(monitor);
      }
    }
  }

  Process {
    id: clientsQuery
    command: [Config.mmsg, "get", "all-clients"]
    stdout: StdioCollector {
      onStreamFinished: {
        const callback = comp.windowsCallback;
        comp.windowsCallback = null;
        if (callback) callback(Comp.mangoWindows(this.text));
      }
    }
  }
}
