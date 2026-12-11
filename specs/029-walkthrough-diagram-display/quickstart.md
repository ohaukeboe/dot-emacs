# Quickstart: check that diagrams stay rendered

## Automated

1. Run the walkthrough suite:

   ```bash
   nix build .#test-walkthrough -L
   ```

   Expected: it passes, and the new test about font-lock and diagram images is in the report.

2. Take the fix out of `walkthrough-mode` and run the suite again. Expected: only the new test fails.

## By hand, in a graphical Emacs

1. Deploy the change, or evaluate the new `walkthrough.el` in Emacs.
2. Open a walkthrough with three or more Mermaid diagrams, for example `mottak.json` in `vitalia-narko`.
3. Scroll through the whole buffer and back to the top. Expected: every diagram shows as an image (SC-001).
4. Mark a finding. Expected: every diagram still shows as an image (SC-002).
5. Press `TAB` on a diagram, scroll away and back. Expected: its source still shows. Press `TAB` again. Expected: the image shows.
6. Open an Org file with svg-tag-mode tags. Expected: the tags look as before (FR-007).
