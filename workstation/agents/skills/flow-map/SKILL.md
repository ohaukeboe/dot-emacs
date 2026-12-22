---
name: flow-map
description: Make a flow map of an application as an artifact page, like a Figma prototype flow - a real screenshot of every screen, an arrow from every button and link to the screen it opens, colour-coded for forward, back, cancel and save, with the places where state (a draft, a form, a cart) is kept between screens and where it is cleared. Use whenever the user asks for a flow map, flow diagram, screen map, navigation map, user flow, "where does each button go", an overview of the screens of an app or of one part of it, or wants to see where back and cancel lead. Takes an optional argument that narrows the map to one section of the app (a route, a flow or a feature).
argument-hint: "[section: a route, flow or feature; empty for the whole app]"
---

# Flow map

Make one page that shows how a person moves through an application. Each screen is a screenshot of the running app, not
a drawing, and each arrow starts at the real button that follows it. The reader uses the page to check the navigation:
where Back, Cancel and the main buttons go, and what happens to the data on the way.

Four things matter most:

- **It is the real app.** Take every screen from the code as it is now, in a browser. A drawn approximation hides the
  details the reader came to check.
- **Every button has its arrow.** Include each button and link on a screen that leads somewhere, also the ones that go
  back, cancel or stay on the same screen. A missing arrow reads as "this button does nothing".
- **The code decides, not the labels.** Read the handler of each button to find where it goes and what it changes.
  A "Cancel" that also empties a draft, or a "Back" that goes to a different screen after a search, is what the reader
  needs to see.
- **State is visible.** Show on which screens the app keeps data between screens (sessionStorage, localStorage,
  memory, the URL), and where it writes, reads and clears that data.

Write the page and all labels in the language the user writes in, and use the app's own words for its screens and
buttons.

## 1. Set the scope

The argument, if there is one, names the section to map: a route prefix (`/admin/orders`), a flow ("checkout",
"mottak") or a feature ("user settings"). Find the screens that belong to it in the router and in the code that links
to it. Add the screen the section starts from (often a home or menu screen) and the screen it ends on, so that the
arrows into and out of the section have a target.

With no argument, map the whole app. If it has more than about 25 screens, make one flow for each top-level section, and
tell the user which sections you included.

If the argument matches nothing, or matches more than one section, list what you found and ask one question.

## 2. Read the flows from the code

For each screen in scope, write down:

1. Its route, its title as the screen shows it, and the data it needs to show (URL parameters, state from an earlier
   screen, data from the backend).
2. Each button and link: its text, where it goes, and on which condition. Follow the handler to the end: `router.back()`
   against `router.push()`, redirects, guards, a different target after a search than after a scan.
3. What each one does to the state: writes, changes, keeps or clears it.
4. The redirects with no button (a screen opened without its data sends the user on). Leave them out of the arrows,
   but tell the user about them.

Also find where the state lives and everything that clears it, including what has no button: a reload, closing the
tab, signing out, a page that clears it each time it shows.

Then group the screens into flows. A flow is one task from start to end. Put its main path on one row from left to
right. Put side screens (search, a help screen, a signed or saved state) on a second row, below the screen they
branch from.

## 3. Run the app with data

The screenshots need the app running with realistic data on every screen.

1. Start the app as the project starts it for development. Read the README, `package.json`, `justfile` or the
   project's `CLAUDE.md`. If the project has its own screenshot or end-to-end tooling, use it.
2. If the backend cannot run (it needs Docker, a database or credentials you do not have), write a small mock server
   in a scratch directory that answers the calls the screens in scope make. Read the API client code to get the paths
   and the response shapes. Make up plain test data, and say in the page that the data is made up.
3. Turn sign-in off the way the project allows for development, or use a test user. Never use real credentials: if
   sign-in cannot be passed, stop and ask the user.
4. In the Claude Code sandbox, each command has its own network. Start the app, the mock server and the capture in
   **one** command, and stop them at the end of it.

## 4. Capture the screens

`scripts/capture.mjs` drives the app in headless Chromium. For each screen it saves a WebP screenshot and the place
of every button, link, input and heading on it in `manifest.json`. The page uses those places to start the arrows at
the real buttons.

Write a plan that reaches every screen in the state you want to show:

```json
{
  "base": "http://localhost:3000",
  "viewport": { "width": 390, "height": 844, "scale": 2, "mobile": true },
  "hide": ["nextjs-portal"],
  "blank": ["video"],
  "block": ["*fonts.googleapis.com*"],
  "proxyHosts": ["https://*.cdn.example.com/*"],
  "steps": [
    { "go": "/" },
    { "shot": "home" },
    { "click": "New order" },
    { "type": ["Item", "Apples"] },
    { "shot": "form" },
    { "go": "/orders/confirm", "waitText": "Confirm order" },
    { "storage": { "kind": "session", "key": "app.draft", "value": { "item": "Apples" } } },
    { "eval": "document.querySelector('#total').scrollIntoView()" },
    { "wait": 1000 },
    { "shot": "confirm" }
  ]
}
```

| Field          | Meaning                                                                               |
|----------------|---------------------------------------------------------------------------------------|
| `viewport`     | The device size. Use a phone for a mobile app, and about 1280 by 800 for a desktop app. |
| `hide`         | CSS selectors to hide in each screenshot, such as a dev-tools badge.                 |
| `blank`        | Selectors to make invisible but keep in place, such as a fake camera feed.           |
| `block`        | URL patterns to fail at once. A request that hangs stops the page from loading.      |
| `proxyHosts`   | URL patterns to fetch through curl, for fonts and icons on a CDN. Chromium does not use the sandbox proxy. |
| `go`           | Opens a path. `waitText` waits until that text shows.                               |
| `click`        | Clicks the smallest visible button, link or label whose text contains this text.     |
| `type`         | Types into the input with this label, aria-label or placeholder.                     |
| `storage`      | Sets a sessionStorage or localStorage item on the current origin.                    |
| `eval`         | Runs JavaScript in the page.                                                         |
| `wait`         | Waits for a number of milliseconds, or until a text shows.                           |
| `shot`         | Saves the screen under this name.                                                    |

Run it with Chromium and Node.js on the path. On NixOS:

```sh
nix-shell -p chromium nodejs --run "node <skill>/scripts/capture.mjs plan.json shots"
```

A screen that is longer than the viewport is captured whole, so that buttons below the fold are in the picture.

**Reach state the way a user does.** State in memory (React state or context, a store) is lost when `go` loads a
new page. Click through to those screens from the screen before. Set state in sessionStorage or localStorage with
`storage`, then `go` to the screen.

Look at every screenshot before you go on: put them side by side with ImageMagick (`magick montage`) and read
the result. Capture again any screen that shows an error, a spinner, an empty list or the wrong state.

If a screen shows something that a headless browser cannot make, such as a camera picture, `blank` it. Then draw a
plain stand-in in the page's `OVERLAY` (step 5), and say in the page what the stand-in replaces.

## 5. Build the page

1. Copy `assets/template.html` to a scratch directory. It holds the page: the canvas (drag, zoom, a button for each
   flow), the legend with a checkbox for each kind of arrow, focus on a screen by a click, and the arrows of a button
   lit when the pointer is on it.
2. Replace the example flow between `// ---------- FLOWS` and the loop that draws the flows. Write one block for
   each flow, as the example does:
   - `mk({id, x: col(i), y: R0 or R1, img, title, route})` places a screen. `img` is the shot name.
   - Start each arrow at the button it belongs to: `btn(card, 'Text')` for the right edge at the button's height,
     `back(card)` for the back link, `A(card, 'Text')` for any edge or the centre of an element. Route it with
     `orth(start, ['x', …], ['y', …], …)`, in straight lines only.
   - `k` is the kind: `fwd`, `back`, `cancel` or `done` (saves or ends the task). Start `tip` with the
     button's text, followed by what it does: the page finds the button from it.
   - Add a short label (`l`) only where the arrow needs a condition or a result: "after a search", "empties the
     draft", "stores".
   - `cancel(card, L, label, tip)` joins all cancel arrows of row 0 into one line above the screens.
   - `keep` draws a dotted zone around the screens that keep the state, with a note on where it lives and what
     clears it, and a chip under each screen that writes, reads or clears it. Leave it out of a flow without state.
3. Set `BACK` and `CANCEL` to the texts the app's back link and cancel button show. Rename the legend labels, the
   `<title>`, the `claude:search` text and the hidden `<h1>` to the app's words.
4. Put the screenshots in:

   ```sh
   node <skill>/scripts/build.mjs page.html shots flow-map.html
   ```

## 6. Check the page

1. Open `flow-map.html` in headless Chromium and look at it: use `capture.mjs` with a desktop viewport and a
   `block` for the font hosts, and `shot` each flow (`eval` a click on its button in the bottom panel).
2. Check that every arrow starts at its button and ends at a screen, that no label sits on top of another label or a
   button, and that the chips and the zone note do not overlap. Move a route with `['x', …]` and `['y', …]` steps, or
   move a label, until it reads clearly.
3. Compare the arrows with your notes from step 2: one arrow for each button and condition.

## 7. Deliver it

If a `claude-artifacts` server is connected, call its `guide` tool first, then make the page an artifact and give the
user the link. Otherwise keep `flow-map.html` and give its absolute path. Never put the page in the project's
repository unless the user asks.

In the reply, say:

- which section and flows the page covers;
- that the screens are screenshots of the app on the current branch, and which data was made up;
- the redirects with no button that the page leaves out, and any screen you could not capture, with the reason.

Keep the plan, the mock server and the build files in the scratch directory, and give the user their path, so that the
map can be made again after the next change.
