# Feature Specification: Walkthrough diagrams stay rendered

**Feature Branch**: `029-walkthrough-diagram-display`

**Created**: 2026-12-11

**Status**: Draft

**Input**: User description: "Make it so the walkthrough mode can render the diagrams it generates"

## Context

A walkthrough, project tour, project audit or plan can hold diagrams in a step's explanation (GLOSSARY.md: *Walkthrough*, *Design step*). ADR 0012 decides that a fenced `mermaid` block shows as a rendered image, and a fenced `text` block shows as it is.

The render part works today. When a walkthrough opens, each Mermaid diagram is rendered and its image is in the cache. But the image does not stay on screen. As soon as Emacs colours the part of the buffer that holds a diagram, the image goes away and the diagram source shows in its place. A check on an open walkthrough with three Mermaid diagrams found the image removed from the two diagrams that were on screen, and still present only on the diagram that was not yet shown. The image file of each diagram was in the cache.

So the user almost never sees a diagram as an image, and the design step, which always opens with a diagram, shows Mermaid source.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - See each Mermaid diagram as an image (Priority: P1)

The user opens a walkthrough in a graphical Emacs frame. Each Mermaid diagram in an explanation shows as its image, and stays an image while the user reads, scrolls and moves between steps.

**Why this priority**: This is the feature. Without it, the agent's diagrams show as source, and the user must read Mermaid syntax to understand the design step.

**Independent Test**: Open a walkthrough whose design step and one other step hold a Mermaid diagram. Scroll through the whole buffer, then go back to each diagram. Each diagram shows as an image.

**Acceptance Scenarios**:

1. **Given** a walkthrough with a Mermaid diagram in its design step, **When** the user opens it in a graphical frame, **Then** the diagram shows as an image.
2. **Given** an open walkthrough that shows a diagram as an image, **When** the user scrolls the diagram out of view and back, **Then** the diagram still shows as an image.
3. **Given** an open walkthrough with diagrams in several steps, **When** the user moves to each step in turn, **Then** each diagram shows as an image when it comes into view.
4. **Given** an open walkthrough that shows its diagrams as images, **When** the user marks a finding, replies to one, adds a comment or refreshes the buffer, **Then** every diagram still shows as an image.
5. **Given** an open walkthrough, **When** Emacs fontifies the code of a step in the background, **Then** no diagram of that step loses its image.

---

### User Story 2 - Switch between a diagram's image and its source (Priority: P2)

The user wants to read or quote the Mermaid source of a diagram. `TAB` on the diagram shows its source, and `TAB` again shows the image. This exists today; it must keep working, and the choice must hold until the user changes it.

**Why this priority**: The user needs the source to comment on a detail or to copy it. It depends on Story 1, because without a stable image there is nothing to switch back to.

**Independent Test**: On a rendered diagram, press `TAB`, scroll away and back, then press `TAB` again.

**Acceptance Scenarios**:

1. **Given** a diagram that shows as an image, **When** the user presses `TAB` on it, **Then** its source shows, and it stays shown after the user scrolls away and back.
2. **Given** a diagram that shows its source after `TAB`, **When** the user presses `TAB` again, **Then** its image shows and stays shown.

---

### Edge Cases

- **Terminal frame**: the frame cannot show images. Each diagram shows its source, as today, and nothing fails.
- **No renderer**: pele.el or its native module is not there. Each diagram shows its source, as today, and the walkthrough still installs and opens.
- **Image missing from the cache**: the theme changed after the walkthrough was installed. The diagram shows its source until the background render is done, then shows its image, and keeps it (ADR 0012).
- **Diagram that does not render**: validation already refuses it when the agent installs the walkthrough. Nothing changes here.
- **Text diagram**: a fenced `text` block shows as it is, never as an image (ADR 0012).
- **Same diagram twice**: two steps hold the same Mermaid source. Both show the image.
- **Diagram wider than the window**: the image is scaled down to the window's body width, as today.
- **Comment on a diagram**: `@ c` and `@ d` on a diagram still comment on the whole diagram, whether it shows as an image or as source.
- **Other buffers**: the change must not change how other buffers show images or colour their text, for example Org buffers with the document look, which manage their own display properties.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: In a graphical frame, a walkthrough buffer MUST show each Mermaid diagram whose image is in the cache as that image, from the moment the diagram first comes into view.
- **FR-002**: A diagram's image MUST stay shown through scrolling, moving between steps, background fontification of code, colouring of the buffer, and every refresh of the buffer.
- **FR-003**: A diagram that the user switched to its source with `TAB` MUST keep showing its source until the user presses `TAB` again, or the buffer is refreshed.
- **FR-004**: A diagram whose image is rendered in the background (after a theme change) MUST show the image when the render is done, and keep it per FR-002.
- **FR-005**: The behaviour MUST be the same for every kind of walkthrough: a walkthrough of a change, a project tour, a project audit and a plan.
- **FR-006**: The fallbacks of ADR 0012 MUST stay: source in a terminal frame, source without a renderer, and no install failure without a renderer.
- **FR-007**: The change MUST NOT change how buffers other than walkthrough buffers show images or text.
- **FR-008**: The automated walkthrough tests MUST include a case that fails when a diagram loses its image after the buffer is fontified, so this regression is caught before commit.

### Key Entities

- **Mermaid diagram**: a fenced `mermaid` block in a step's explanation. It has its source, and one cached image for each set of theme colours.
- **Diagram view**: what the buffer shows for one diagram at one time: its image or its source. The user changes it with `TAB`.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: In a graphical frame, 100% of the Mermaid diagrams with a cached image show as images after the user scrolls through the whole walkthrough once and back to the top.
- **SC-002**: After the user marks a finding and the buffer refreshes, 100% of the diagrams that showed as images still show as images.
- **SC-003**: A walkthrough with three or more diagrams opens with no visible delay compared with today, and the user sees no flicker from source to image while scrolling.
- **SC-004**: The automated test suite of the walkthrough fails when the fix is taken out, and passes with it.

## Assumptions

- The user means Mermaid diagrams. Text diagrams stay text, as ADR 0012 decides. No other diagram language (PlantUML, Graphviz) is in scope.
- Rendering itself works: the renderer writes a correct image to the cache, as the real-render test suite shows. This feature is about keeping the image on screen, not about how it is drawn.
- The cause seen on the user's machine: when Emacs colours a region of the walkthrough buffer, it clears the display property that holds the image. The global value of the list of properties that colouring clears contains `display`, and the walkthrough buffer does not protect its images from it. The plan must decide whether to fix the walkthrough buffer, the source of that global value, or both, under FR-007.
- No ADR changes: ADR 0012 already says a Mermaid block shows as an image. This feature makes the buffer keep that promise.
- Design documents (Org) are out of scope. They draw their diagrams in a different way.
