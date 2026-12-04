#!/usr/bin/env bash
# Render an Org file the way the config shows it, without a screen.
# Usage: render.sh FILE OUT.png [ELISP]
#   ELISP is evaluated in FILE's buffer before the capture.
# Env: RENDER_SECTIONS (config.org headings to load), EMACS (binary).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
repo=$(git -C "$here" rev-parse --show-toplevel)
file=$(realpath "$1") out=$(realpath -m "$2") eval=${3:-}

weston=$(nix build --no-link --print-out-paths --inputs-from "$repo" nixpkgs#weston)
if [ -z "${EMACS:-}" ]; then
	gen=$(nix build --no-link --print-out-paths \
		"$repo#homeConfigurations.\"oskar@x86_64-linux\".activationPackage" | tail -1)
	EMACS=$(readlink -f "$gen/home-path/bin/emacs")
fi

# Short private runtime dir: a scratchpad path pushes the socket past the
# 108-byte limit, and /run/user/1000 is not writable in the sandbox.
export XDG_RUNTIME_DIR
XDG_RUNTIME_DIR=$(mktemp -d /tmp/er.XXXX)
"$weston/bin/weston" --backend=headless --renderer=pixman --socket=wl-r \
	--width=1400 --height=1000 --idle-time=0 >"$out.weston.log" 2>&1 &
W=$!
trap 'kill $W 2>/dev/null; rm -rf "$XDG_RUNTIME_DIR"' EXIT
# Render a copy: a read-only file (the sandbox makes .claude/ read-only)
# hangs the render until its timeout.
cp "$file" "$XDG_RUNTIME_DIR/" && file="$XDG_RUNTIME_DIR/$(basename "$file")" && chmod u+w "$file"
for _ in $(seq 50); do
	[ -S "$XDG_RUNTIME_DIR/wl-r" ] && break
	sleep 0.1
done

unset DISPLAY
rm -f "$out"
GDK_BACKEND=wayland WAYLAND_DISPLAY=wl-r \
	RENDER_CONFIG="$repo/workstation/emacs/config.org" \
	RENDER_SECTIONS="${RENDER_SECTIONS:-Theme,Olivetti,Org,Org-modern,SVG tag,Document look}" \
	RENDER_FILE="$file" RENDER_OUT="$out" RENDER_EVAL="$eval" \
	timeout 60 "$EMACS" -Q -l "$here/render.el" 2>&1 |
	grep -v -E 'MESA|driver|amdgpu|dri3|Gdk-CRITICAL|^$' | tail -15 || true
[ -s "$out" ] || {
	echo "no image; see $out.log" >&2
	exit 1
}
grep -E '^render: ' "$out.log" || true
echo "$out"
