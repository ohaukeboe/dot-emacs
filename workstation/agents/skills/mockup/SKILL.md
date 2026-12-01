---
name: mockup
description: Make a mockup of a UI as a page of side-by-side design options, built from the design system that the target already uses and limited to what the target platform can do. Use whenever the user asks for a mockup, a mock, a mock page, a wireframe, design options, design variants or "what could this look like" for a screen, component, page, panel or popup, before any of it is implemented. Covers React web apps, React Native apps, Emacs configuration and Quickshell (QML), and any other UI by the same method.
---

# Mockup

Turn "I want a mockup of X" into one page that shows several design options
for X next to each other. The user picks between them quickly, so two things
matter more than polish:

- **It looks like the real thing.** Every colour, size, font and component
  comes from the design system the target already uses. An option that looks
  good only because it left that system is useless: it cannot be compared with
  the UI around it.
- **It can be built.** Each option uses only what the target platform and the
  project's installed libraries support. A mockup that shows a blur, a hover
  effect or a layout the target cannot do sends the user down a dead end.

A mockup is a picture, not an implementation. Don't edit the project's code,
and don't start implementing an option until the user picks one.

## 1. Pin the target

Name the exact surface the mockup is for: which application, which screen or
component, and in which state. "The settings page of the web app", "the audio
popup of the Quickshell rail", "the mode line in Emacs".

If the request leaves that open and the repository gives no single answer,
ask one question. Otherwise go on.

## 2. Find the design system that the target uses

A repository can hold several design systems: a monorepo with a web app and a
mobile app, or a dotfiles repository that themes Emacs, a shell and a terminal
each in its own way. Use the one that the **target** uses, found from the
target's own code, not the first or the largest one in the repository.

1. Open the code that draws the target, or the nearest existing sibling when
   the target is new (the screen next to it, another popup of the same kind).
2. Follow its imports and references to where its look comes from: a token or
   theme file, a component library, a stylesheet, a list of faces.
3. Read the documentation of that system if there is any: a README beside the
   components, Storybook stories, a design section in `AGENTS.md` or
   `CLAUDE.md`. Rules written there ("no literal colours", "selected things
   are filled with `fg`") bind the mockup as they bind the code.

Then read the reference file for the platform. Each one says where the design
system usually lives, what the platform cannot do, and how to draw it in HTML:

| Target                        | Read                         |
|-------------------------------|------------------------------|
| React web application         | `references/react.md`        |
| React Native application      | `references/react-native.md` |
| Emacs                         | `references/emacs.md`        |
| Quickshell (QML)              | `references/quickshell.md`   |
| Anything else                 | `references/other.md`        |

When the target has no design system of its own, say so in one line and take
the values from the existing screens closest to the target. Don't invent a
system, and don't borrow one from another part of the repository.

## 3. Collect the tokens and the components

Copy the real values out of the source. Never estimate a colour from memory
of a theme's name, and never round a size.

- **Tokens**: colours, the font families and sizes, weights, radii, spacing
  steps, border widths, shadows, animation lengths and easings. Keep the
  project's token names: the mockup's CSS variables carry the same names
  (`--island`, `--font-body`, `--card-radius`), so the user can read the
  mockup against the code.
- **Components**: the ones the target would be built from (buttons, rows,
  cards, list items, headers, inputs). For each, read its source and note its
  measures, its states (idle, hover, pressed, selected, disabled) and which
  tokens it uses.
- **Themes**: which of light and dark the target has. A target with one theme
  gets a mockup in that theme only.
- **Fonts**: the mockup page cannot load the project's font files in most
  cases. Name the real family first in the `font-family` stack, so it is used
  when it is installed on the user's machine, then the closest generic family.

## 4. Draw the design system in HTML

The mockup is an HTML page, whatever the target is.

- When the target is drawn with HTML and CSS, reuse the project's own CSS
  values and class structure as far as one self-contained page allows.
- When it is not (QML, Emacs, native mobile views), make stand-in components
  in HTML and CSS that look like the real ones: one small CSS class for each
  real component, named after it, with its real measures and tokens. Build
  every option from these stand-ins only. This keeps the options honest: an
  option cannot use a surface that the real component set does not have
  without it showing as a new class.

Draw at the real size, one CSS pixel for one logical pixel of the target, and
put the mockup in its real surroundings: a phone screen of the right size, an
Emacs frame, the screen edge that a panel is attached to. Size and context
are part of what the user judges.

Fill it with realistic content: plausible names, lengths and counts, and the
awkward cases the real UI meets (a long title, an empty list, an error).

## 5. Stay inside what the target can do

Before drawing an option, check each thing it relies on against the
platform's reference file and the project's dependencies:

- a visual effect (blur, shadow, gradient, rounded corner, transparency);
- a layout (grid, overlap, free positioning, scrolling in two directions);
- an interaction (hover, drag, swipe, keyboard-only use);
- a component or library that the project does not have yet.

If the platform cannot do it, leave it out. If it can but the project lacks
the component, token or library, the option may use it, and its notes must
say what would have to be added. If you are not sure that something is
supported, look it up in the platform's or library's documentation instead of
assuming.

## 6. Make options that differ

Make three options unless the user asks for another number. They must differ
in something the user would have to decide: structure, hierarchy, density,
where an action lives, how a flow is split. Three options that differ only in
a colour or a radius are one option.

- Make one option the smallest step from what exists today.
- Give each option a letter and a short name ("A · Inline", "B · Detail
  page").
- When the target has states that change the decision (empty, loading,
  selected, error), show them as extra frames under the option instead of
  describing them.

Under each option put a short note, in the page's own neutral style, with:

- what sets it apart, in one sentence;
- what it reuses and what it would need new (a component, a token, a
  dependency), or "nothing new";
- its cost or risk, if it has one.

## 7. Lay out the page

- Options side by side when they fit at real size, otherwise stacked. Same
  content in every option, so only the design differs.
- Keep the page's own chrome (option labels, notes, background) plain and
  clearly apart from the mockups, so nobody mistakes it for part of a design.
- When the project already shows the target, add the current design as a
  first frame labelled "Now".
- One self-contained file: inline CSS, no external requests. Use JavaScript
  only where an option's point is an interaction.

## 8. Publish and report

- With the `Artifact` tool available, publish the page as an artifact and
  follow that tool's own rules (they may require loading a design skill
  first). Those rules govern the page's chrome and its mechanics. The look of
  the mockups themselves comes from the project's design system only.
- Without it, write the file to `$TMPDIR/mockups/<target>.html` and give the
  user its full path.
- Never write the mockup into the repository unless the user asks for it.

Then report in a few lines:

- the design system used and the files it was read from;
- one line for each option;
- anything left out because the target cannot do it, and anything an option
  needs that the project lacks;
- your recommendation, in one sentence.

When the user asks for changes, publish the same page again with the options
they dropped removed, and keep the letters of the ones that stay.
