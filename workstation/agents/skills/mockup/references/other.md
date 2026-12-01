# Other targets

The same method applies to any UI: a terminal UI, a native desktop toolkit
(GTK, Qt Widgets, SwiftUI), a web framework other than React, a static site,
an e-mail template, a status bar.

1. **Find where the look comes from.** Start from the code that draws the
   target and follow it to its theme, stylesheet, palette or widget set.
2. **Find what the platform cannot do.** Read the toolkit's documentation for
   the version in use. Ask, for each option: can it draw this shape, this
   effect, this layout? Can it take this input? Typical limits:
   - a terminal UI has a character grid, 16, 256 or 24-bit colours, box
     drawing characters and no images;
   - an e-mail template has table layout, inline styles and no JavaScript;
   - a native toolkit has its platform's standard controls, and custom
     drawing is expensive.
3. **Draw stand-in components** in HTML and CSS, one class for each real
   widget, with only the properties the real widget has.
4. **Show it in context** at its real size: a terminal window with the right
   number of columns and rows, a desktop window with its title bar, an e-mail
   client's reading pane.
