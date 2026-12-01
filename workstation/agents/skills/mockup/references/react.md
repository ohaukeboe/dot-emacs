# React web application

## Where the design system lives

Start from the target's component file and follow its imports. Typical places:

- **Tailwind**: `tailwind.config.*` (v3) or the `@theme` block in the main CSS
  file (v4). The theme's values are the tokens. Class names used in the
  target's siblings show which steps of the scale are in use.
- **CSS variables**: `:root` and `.dark` blocks in `globals.css`,
  `index.css`, `tokens.css` or `theme.css`.
- **shadcn/ui**: `components.json` and the copied components under
  `components/ui/`. These files are the component definitions: read the ones
  the target would use, with their variants.
- **A component library** (MUI, Chakra, Mantine, Ant Design, Radix Themes):
  the `createTheme`/`extendTheme`/provider call holds the overrides. The
  library's defaults apply for everything it leaves out, so look those up for
  the installed version instead of recalling them.
- **CSS-in-JS or CSS modules**: a `theme.ts` or `tokens.ts`, and the styles
  beside each component.
- **Storybook** (`.storybook/`, `*.stories.*`): the list of components and
  their states.

In a monorepo, find the application that owns the target first, then the
shared UI package it imports (`packages/ui` or similar). Another application
in the same repository may use a different system.

## What constrains the options

- Only components that exist in the project or in its installed library, with
  the variants and props they have. A new variant or a new component is
  allowed, and the option's note names it.
- The versions in `package.json`: a component or prop from a newer major
  version of the library is not available.
- The browsers the project targets, when an option depends on a recent CSS
  feature.
- The breakpoints the project defines. Show a narrow frame too when the
  target is used on phones.
- Whether the target is a server-rendered page or a client component, when an
  option depends on client-side state.
- Accessibility the library gives for free (focus rings, keyboard use of
  menus and dialogs) should not be lost in an option built from plain
  elements.

## Drawing it

The mockup page cannot import the project's packages. Copy the token values
into CSS variables with the project's names and write each component as a
small CSS class with the same measures as the real one. For Tailwind
projects, write plain CSS with the resolved values of the classes the
project uses, so the page needs no build step and no external script.

Draw desktop options in a frame as wide as the application's content area,
with its real navigation around the target when that affects the design.
