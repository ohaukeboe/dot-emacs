pragma Singleton
pragma ComponentBehavior: Bound

// The workspaces island's view of the compositor (specs/014-quickshell-rail
// research R1): Mango's tags or Umbriel's workspaces, both from Compositor
// (specs/024-umbriel-session) in one shape (compositor.mjs).
import QtQuick
import Quickshell
import "compositor.mjs" as Comp

Singleton {
  // Output name to [{index, label, active, urgent, clients, layout}], in order.
  readonly property var monitors: Compositor.workspaces
  readonly property bool connected: Compositor.connected

  // Occupied workspaces and the active one; empty ones are not shown.
  function visible(monitor) {
    return Comp.shown(monitors[monitor]);
  }

  function view(monitor, index) {
    Compositor.switchTo(monitor, index);
  }

  function toggleView(monitor, index) {
    Compositor.toggleView(monitor, index);
  }
}
