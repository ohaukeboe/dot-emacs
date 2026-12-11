# Data model: Walkthrough diagrams stay rendered

No new data. The feature keeps one existing state stable.

## Mermaid diagram (existing)

- **Source**: the text of a fenced `mermaid` block in a step's explanation.
- **Cache file**: `<git-dir>/walkthroughs/diagrams/<sha256 of source and theme colours>.svg`.
- **Buffer marks**: the block's text carries `walkthrough-diagram` (the cache file) and `keymap` (`walkthrough-diagram-map`).

## Diagram view (existing)

The block's `display` text property holds the view.

| State  | `display`      | Entered by                                           |
|--------|----------------|------------------------------------------------------|
| Image  | an SVG image   | buffer insert or refresh; `TAB`; background render   |
| Source | absent         | `TAB`; terminal frame; no renderer; image not cached |

Rule this feature adds: only the events in the table change the state. Font-lock never does (FR-002, FR-003).
