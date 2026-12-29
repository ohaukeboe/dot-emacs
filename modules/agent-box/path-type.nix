# A path in the box policy. `~` is the home directory and `%t` the runtime
# directory of the user who starts the box. scripts/agent-box-root.sh expands
# both. Other characters have a meaning for systemd or hide the real target.
lib:
{
  # Some applications have a space in their profile directory. Only for hidden
  # paths: the others also go into tmpfiles rules and shell checks.
  spaces ? false,
}:
let
  chars = "A-Za-z0-9._@+" + lib.optionalString spaces " " + "-";
in
lib.types.addCheck (lib.types.strMatching "^(%t|(~|%t)?(/[${chars}]+)+)$") (
  p: !(lib.elem ".." (lib.splitString "/" p))
)
