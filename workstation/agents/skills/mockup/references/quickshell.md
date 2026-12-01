# Quickshell (QML)

## Where the design system lives

Quickshell configurations are QtQuick. Follow the target's QML file to what it
imports from its own directory:

- **A README or design document** beside the QML files. When it lists tokens
  and components, it is the authority: read it first and follow its rules.
- **A token singleton**: usually `Config.qml`, `Theme.qml`, `Appearance.qml`
  or `Colors.qml` (marked `pragma Singleton`). It holds the colours, radii,
  font names and sizes, spacing and animation lengths.
- **Reusable components**: the capitalised `.qml` files in the same
  directory or a `components/` directory (a card, a row, a button, a title, a
  slider). Read each one that the target would use: its size, its radius, its
  colours for each state, its animations.
- **Generated colours**: some configurations take the palette from a
  generated file (matugen, pywal, a Nix-rendered file). Use the values that
  are active now.
- **The window**: the `PanelWindow`, `PopupWindow` or `FloatingWindow` that
  holds the target, with its anchors, margins, exclusive zone and layer.

## What the platform can and cannot do

QtQuick can draw most of what CSS can, so the limit is more often the
project's own component set and rules than the toolkit.

- **Surfaces** are layer-shell windows fixed to screen edges or popups fixed
  to an anchor item. A surface cannot leave its window: a popup that grows
  needs a window that is large enough, or one that resizes. Draw the screen
  edge and the anchor, because position is part of the design.
- **Layout** is anchors, `Row`/`Column`/`Grid`, and `RowLayout`/
  `ColumnLayout`/`GridLayout`. There is no flowing document layout. Text
  wraps or elides only where it is told to, and every item has an explicit or
  implicit size.
- **Shapes**: `Rectangle` gives rounded corners (also one radius for each
  corner in recent Qt versions), borders and simple gradients. Other shapes
  need `Shape` paths or an image.
- **Effects**: shadow, blur and masking go through `MultiEffect` or a layer.
  They cost a render pass, and blur of what lies behind the window is the
  compositor's job, not Quickshell's. Use an effect only when the project
  already does.
- **Transparency**: the window can be transparent, and the compositor shows
  what is behind it. Rounded corners of a window are drawn by the content.
- **Input**: hover, click, scroll and drag are available through `MouseArea`
  and the handlers. Keyboard focus goes only to a window that asks for it, so
  a bar is used with the mouse and a launcher or picker with the keyboard.
  Global shortcuts and IPC calls come from the compositor's configuration.
- **Animation** is cheap and expected: `Behavior`, `NumberAnimation`,
  states and transitions. Use the project's durations and easing.
- **Icons** are glyphs of an icon font or files of the system icon theme.
- **Data**: an option may show only what Quickshell's services or a process
  the project can run are able to supply (audio, network, battery, tray,
  notifications, the compositor's workspaces and windows).

## Drawing it

Copy each token to a CSS variable with the same name, and make one CSS class
for each QML component, named after it, with its real size, radius and state
colours. Lay out with flexbox rows and columns, which map to QML layouts.
Animate with CSS transitions that use the token durations and an easing close
to the project's (`Easing.OutCubic` is `cubic-bezier(0.33, 1, 0.68, 1)`).

Draw the target at its real pixel size on a backdrop that stands for the
screen: a muted wallpaper or a window, with the panel at the right edge of
that screen. Show a popup together with the item that opens it.

After the user picks an option and it is implemented, check the result on
the real screen with the project's verification skill if it has one.
