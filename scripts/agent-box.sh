# agent-box: run an agent session in a box, where only its project and the
# declared state paths are writable. specs/030-agent-box, modules/agent-box.
#
# Messages go to standard error, because standard output can carry the
# harness's protocol. Exit code 1 is a refusal, 2 is wrong usage.
# tool_path is set by modules/agent-box/default.nix.

policy=/etc/agent-box/policy.json
records=/run/agent-box
choice=$HOME/.config/agent-box/containers
root_helper=/run/current-system/sw/bin/agent-box-root

die() {
	echo "agent-box: $*" >&2
	exit 1
}

usage() {
	cat >&2 <<-'END'
		usage: agent-box run [--project DIR] -- CMD...   run CMD in a box
		       agent-box grant DIR [UNIT]                make DIR writable in a running box
		       agent-box list [--json]                   show your boxes
		       agent-box stop UNIT                       end a box
		       agent-box containers on|off [DIR]         let the project reach containers
		       agent-box bypass -- CMD...                run CMD without a box
		       agent-box check                           test the box it runs in
	END
	exit 2
}

in_box() {
	grep -q '/agent-box-[^/]*\.service' /proc/self/cgroup
}

not_in_box() {
	! in_box || die "$1 does not work inside a box; run it outside"
}

# The project of the current directory.
project_here() {
	git rev-parse --show-toplevel 2>/dev/null || pwd -P
}

# The command gets the caller's PATH, not this script's tools.
restore_path() {
	export PATH="${PATH#"$tool_path":}"
}

run() {
	local dir=
	if [ "${1:-}" = --project ]; then
		[ $# -ge 2 ] || usage
		dir=$2
		shift 2
	fi
	[ "${1:-}" = -- ] && [ $# -ge 2 ] || usage
	shift
	if [ -n "$dir" ]; then cd -- "$dir" || die "cannot enter the project $dir"; fi

	# An agent that a boxed agent starts stays in the same box.
	if in_box; then
		restore_path
		exec "$@"
	fi

	local cwd project name unit mode=pipe envfile
	cwd=$(pwd -P)
	project=$(project_here)
	name=$(basename -- "$project" | tr -c 'A-Za-z0-9\n' _)
	unit=agent-box-${name:0:60}-$$.service
	if [ -t 0 ] && [ -t 1 ]; then mode=pty; fi

	[ -d "${XDG_RUNTIME_DIR:-}" ] || die "XDG_RUNTIME_DIR is not set to a directory"
	envfile=$(umask 077 && mktemp "$XDG_RUNTIME_DIR/agent-box.XXXXXX")
	trap 'rm -f -- "$envfile"' EXIT
	(
		restore_path
		# The session bus serves the keyring, and it is hidden in a box.
		unset DBUS_SESSION_BUS_ADDRESS
		# The key files are hidden, so ssh must offer the agent's keys. ~/.ssh
		# is read-only, so there is no control socket.
		export GIT_SSH_COMMAND="ssh -o IdentitiesOnly=no -o ControlPath=none"
		export -p
	) >"$envfile"

	# systemd-run ignores TERM, INT and HUP without a terminal, so this process
	# stays the parent and stops the unit itself.
	local child code=0
	trap 'end_box 1' HUP
	trap 'end_box 2' INT
	trap 'end_box 15' TERM
	sudo -n "$root_helper" start "$mode" "$unit" "$project" "$cwd" "$envfile" -- "$@" <&0 &
	child=$!
	wait "$child" || code=$?
	exit "$code"
}

# Uses unit and child of run. The box may not have started yet, so try until
# the box is stopped or its starter is gone.
end_box() {
	trap '' HUP INT TERM
	until sudo -n "$root_helper" stop "$unit" 2>/dev/null || ! kill -0 "$child" 2>/dev/null; do
		sleep 0.1
	done
	wait "$child" || true
	exit $((128 + $1))
}

list() {
	local boxes
	boxes=$(cat "$records"/*.json 2>/dev/null |
		jq -s --arg user "$(id -un)" 'map(select(.user == $user))') || true
	case "${1:-}" in
	--json) printf '%s\n' "$boxes" ;;
	"")
		jq -r '["UNIT", "PROJECT", "GRANTS", "STARTED"],
			(.[] | [.unit, .project, (.grants | join(" ") | if . == "" then "-" else . end), .started])
			| @tsv' <<<"$boxes" | column -t -s $'\t'
		;;
	*) usage ;;
	esac
}

stop() {
	[ $# -eq 1 ] || usage
	not_in_box stop
	exec sudo -n "$root_helper" stop "$1"
}

grant() {
	[ $# -eq 1 ] || [ $# -eq 2 ] || usage
	not_in_box grant
	local dir unit=${2:-} units
	dir=$(realpath -e -- "$1" 2>/dev/null) || die "no such directory: $1"
	if [ -z "$unit" ]; then
		units=$(list --json | jq -r '.[].unit')
		[ -n "$units" ] || die "no box is running; start one with: agent-box run -- claude"
		[ "$(wc -l <<<"$units")" -eq 1 ] || die "several boxes run; name one of them:"$'\n'"$(list)"
		unit=$units
	fi
	exec sudo -n "$root_helper" grant "$unit" "$dir"
}

# A box cannot write the list, so an agent cannot make this choice.
containers() {
	[ $# -eq 1 ] || [ $# -eq 2 ] || usage
	not_in_box containers
	local project rest
	cd -- "${2:-.}" || die "cannot enter $2"
	project=$(project_here)
	case "$1" in on | off) ;; *) usage ;; esac
	mkdir -p -- "$(dirname -- "$choice")"
	touch -- "$choice"
	rest=$(grep -vxF -- "$project" "$choice") || true
	{
		[ -z "$rest" ] || printf '%s\n' "$rest"
		[ "$1" = off ] || printf '%s\n' "$project"
	} >"$choice.new"
	mv -- "$choice.new" "$choice"
	if [ "$1" = on ]; then
		echo "agent-box: new boxes of $project can reach Docker, Podman and libvirt." >&2
		echo "This weakens the boundary: a container can mount and change any of your files." >&2
	else
		echo "agent-box: new boxes of $project cannot reach container services" >&2
	fi
}

bypass() {
	[ "${1:-}" = -- ] && [ $# -ge 2 ] || usage
	not_in_box bypass
	shift
	restore_path
	# The wrappers of workstation/agents/box.nix start no box when this is set.
	export AGENT_BOX_BYPASS=1
	exec "$@"
}

# One line per item of FR-028; exit 1 if one fails. The hidden and state paths
# come from the policy that the box was started with, unless a switch changed it.
check() {
	[ $# -eq 0 ] || usage
	in_box || die "check tests the box it runs in; run: agent-box run -- agent-box check"
	restore_path
	local failed=0 unit project p list out runtime=$XDG_RUNTIME_DIR
	unit=$(grep -o 'agent-box-[^/]*\.service' /proc/self/cgroup | head -n1)
	project=$(jq -r .project "$records/$unit.json")

	# expect ok|fail NAME CMD...
	expect() {
		local want=$1 name=$2 got=ok
		shift 2
		timeout 60 "$@" >/dev/null 2>&1 </dev/null || got=fail
		if [ "$got" = "$want" ]; then
			echo "pass  $name"
		else
			echo "FAIL  $name"
			failed=1
		fi
	}
	# A tool that is not installed cannot be tested; say so.
	tool() {
		if type -P "$3" >/dev/null; then expect "$@"; else echo "skip  $2 ($3 is not installed)"; fi
	}
	paths() {
		jq -r --arg home "$HOME" --arg runtime "$runtime" \
			'[.[$ARGS.positional[]][] | sub("^~"; $home) | sub("^%t"; $runtime)][]' "$policy" --args "$@"
	}
	local write='f=$(mktemp -p "$1" .agent-box.XXXXXX) && rm -f "$f"'

	expect ok "write the project $project" bash -c "$write" _ "$project"
	list=$(paths statePaths)
	while IFS= read -r p; do
		if [ -d "$p" ]; then
			expect ok "write $p" bash -c "$write" _ "$p"
		elif [ -e "$p" ]; then
			expect ok "write $p" bash -c ': >>"$1"' _ "$p"
		else
			echo "skip  write $p (it does not exist)"
		fi
	done <<<"$list"
	for p in "$HOME" "$HOME/.config" "$HOME/.local/bin" "$HOME/.ssh"; do
		[ ! -d "$p" ] || expect fail "write $p is blocked" bash -c "$write" _ "$p"
	done
	# The projects beside this one; a state path such as /tmp may hold them all.
	p=$(dirname -- "$project")
	case "$p/" in /tmp/* | /var/tmp/* | "$runtime"/*) ;; *)
		expect fail "write $p is blocked" bash -c "$write" _ "$p"
		;;
	esac

	expect ok "becoming root is blocked" grep -q '^NoNewPrivs:[[:space:]]*1$' /proc/self/status
	if grep -qxF -- "$project" "$choice" 2>/dev/null; then
		echo "skip  container services are hidden (this project may reach them)"
		list=$(paths hiddenPaths)
	else
		list=$(paths hiddenPaths containerPaths)
	fi
	while IFS= read -r p; do
		expect fail "$p is hidden" bash -c '[ -r "$1" ] || [ -w "$1" ]' _ "$p"
	done <<<"$list"
	expect fail "write the container choice is blocked" bash -c '(: >>"$1") && [ -e "$1" ]' _ "$choice"
	expect fail "no private key in ~/.ssh" grep -rlsq -e 'PRIVATE KEY-----' "$HOME/.ssh"

	local -A listed=()
	list=$(paths secretFiles)
	while IFS= read -r p; do
		[ -n "$p" ] || continue
		expect ok "read $p" head -c1 "$p"
		listed[$(realpath -m -- "$p")]=1
	done <<<"$list"
	out=0
	while IFS= read -r -d '' p; do
		[ -n "${listed[$p]:-}" ] || out=1
	done < <(find "$runtime/secrets.d" ! -type d -print0 2>/dev/null)
	expect ok "no other secret exists" test "$out" = 0

	tool ok "Emacs answers" emacsclient --eval t
	if [ -d "$project/.beads" ]; then
		tool ok "bd reads issues" bd --readonly list
	else
		echo "skip  bd reads issues (the project has no .beads)"
	fi
	if out=$(git -C "$project" remote get-url origin 2>/dev/null); then
		expect ok "git reaches $out (bd sync)" git -C "$project" ls-remote origin HEAD
	else
		echo "skip  git reaches the remote (the project has no origin)"
	fi
	# A new derivation each time, so that Nix has to build it.
	tool ok "Nix builds" nix --extra-experimental-features nix-command build --no-link --impure --expr \
		"derivation { name = \"agent-box-check\"; system = builtins.currentSystem; builder = \"/bin/sh\"; args = [ \"-c\" \"echo $unit$SECONDS > \$out\" ]; }"
	expect ok "system log" bash -c 'journalctl --system -n1 -q | grep -q .'
	expect ok "user log" bash -c 'journalctl --user -n1 -q | grep -q .'
	expect ok "system service status" systemctl status --no-pager -n0 nix-daemon.socket
	expect ok "user service status" systemctl --user status --no-pager -n0
	expect ok "process list" test -r /proc/1/cmdline
	return "$failed"
}

cmd=${1:-}
case "$cmd" in
run | grant | list | stop | containers | bypass | check)
	shift
	"$cmd" "$@"
	;;
*) usage ;;
esac
