# The picked sources line as the chooser's answer to
# xdg-desktop-portal-umbriel (specs/024-umbriel-session/contracts/share-chooser.md).
# Read with jq -R; a line that is neither a screen nor a window gives nothing.
if startswith("Monitor: ") then
  { selections: [{ kind: "monitor", output: (ltrimstr("Monitor: ") | split(" ")[0]) }] }
elif startswith("Window: ") then
  (capture(" \\((?<id>[^()]*)\\)$")?.id // null) as $id
  | if $id == null or $id == "" then empty
    else { selections: [{ kind: "window", identifier: $id }] } end
else empty end
