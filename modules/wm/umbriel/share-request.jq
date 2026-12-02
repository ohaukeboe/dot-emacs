# The screen-share portal's chooser request as the picker's sources lines
# (specs/024-umbriel-session/contracts/share-chooser.md): one JSON object
# from xdg-desktop-portal-umbriel in, "Monitor: NAME DESCRIPTION" and
# "Window: TITLE (IDENTIFIER)" lines out, the focused screen first.
def oneline: gsub("[\\r\\n\\t]+"; " ");
(
  (.outputs // []) as $outputs
  | ([$outputs[] | select(.focused == true)] + [$outputs[] | select(.focused != true)])[]
  | "Monitor: \(.name)" + (if (.description // "") != "" then " \(.description | oneline)" else "" end)
),
(
  (.windows // [])[]
  | "Window: \(.title // "" | oneline) (\(.identifier))"
)
