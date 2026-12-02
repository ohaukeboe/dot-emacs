{ lib, ... }:

let
  # The options this tree had as modules/mango, before Umbriel became a
  # compositor of its own; a machine still setting one gets a warning.
  renamed =
    from: to:
    lib.mkRenamedOptionModule (
      [
        "modules"
        "mango"
      ]
      ++ from
    ) to;
in
{
  imports = [
    ./default.nix
    ./displays.nix
    ./session.nix
    ./mango/module.nix
    ./umbriel/default.nix
    (renamed [ "enable" ] [ "modules" "wm" "mango" "enable" ])
    (renamed [ "umbriel" "enable" ] [ "modules" "wm" "umbriel" "enable" ])
    (renamed [ "greeter" "enable" ] [ "modules" "wm" "greeter" "enable" ])
    (renamed [ "terminal" ] [ "modules" "wm" "terminal" ])
    (renamed [ "displays" ] [ "modules" "wm" "displays" ])
    (renamed
      [ "pass" "clipboardClearSeconds" ]
      [ "modules" "quickshell" "pass" "clipboardClearSeconds" ]
    )
  ];
}
