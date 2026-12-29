# agent-box-root: the root half of agent-box, run as
# `sudo -n agent-box-root <subcommand>` through one NOPASSWD rule
# (modules/agent-box, specs/030-agent-box/plan.md).
#
# It starts a box as a transient system service that runs as the caller, makes
# one more directory writable in a running box, and stops one. It trusts no argument, and the path policy comes from a root-owned
# file. Exit code 1 is a refusal, 2 is wrong usage.

export LC_ALL=C
policy=/etc/agent-box/policy.json
records=/run/agent-box

die() {
	echo "agent-box: $*" >&2
	exit 1
}

usage() {
	echo "usage: agent-box-root start pty|pipe UNIT PROJECT CWD ENVFILE -- CMD..." >&2
	echo "       agent-box-root grant UNIT DIR" >&2
	echo "       agent-box-root stop UNIT" >&2
	exit 2
}

uid=${SUDO_UID:-}
[[ $uid =~ ^[1-9][0-9]*$ ]] || die "run this through sudo as an ordinary user"
passwd=$(getent passwd "$uid") || die "no user with uid $uid"
IFS=: read -r user _ _ gid _ home _ <<<"$passwd"
home=$(realpath -e -- "$home")
runtime=/run/user/$uid
# The projects that may reach the container sockets, one path per line. Only the
# user can write it, so it never becomes writable in a box.
choice_dir=$home/.config/agent-box

# Look at paths with the caller's rights, so that the helper tells nothing
# about files that the caller cannot see.
as_user() {
	setpriv --reuid="$uid" --regid="$gid" --init-groups -- env HOME="$home" "$@"
}

# within PATH DIR: PATH is DIR or lies in it.
within() {
	case "${1%/}/" in "${2%/}/"*) return 0 ;; *) return 1 ;; esac
}

check_unit() {
	[[ $1 =~ ^agent-box-[A-Za-z0-9_]+-[0-9]+\.service$ ]] || die "bad unit name: $1"
}

resolve_dir() {
	local d
	d=$(as_user realpath -e -- "$1" 2>/dev/null) || die "no such directory: $1"
	as_user test -d "$d" || die "not a directory: $d"
	# Spaces and % have a meaning in systemd properties.
	[[ $d =~ ^[A-Za-z0-9/._@+-]+$ ]] ||
		die "a path in a box can only have the characters A-Za-z0-9/._@+-, not: $d"
	within "$home" "$d" && die "refusing $d: it is or contains your home directory"
	printf '%s' "$d"
}

# The paths of the policy lists named in the arguments, expanded.
policy_paths() {
	jq -er --arg home "$home" --arg runtime "$runtime" \
		'[.[$ARGS.positional[]][] | sub("^~"; $home) | sub("^%t"; $runtime)] | join("\n")' \
		"$policy" --args "$@" || die "cannot read the path policy $policy"
}

# A bind of a hidden path, or of a directory around one, would show it again.
refuse_hidden() {
	local list p
	list=$(policy_paths hiddenPaths containerPaths)
	while IFS= read -r p; do
		[ -n "$p" ] || continue
		p=$(realpath -m -- "$p")
		if within "$1" "$p" || within "$p" "$1"; then
			die "refusing $1: $p is hidden or read-only in every box"
		fi
	done <<<"$list"$'\n'"$runtime/secrets.d"$'\n'"$choice_dir"
}

check_owner() {
	local record=$records/$1.json
	[ -f "$record" ] && [ "$(jq -r .user "$record")" = "$user" ] ||
		die "no such box of $user: $1"
}

start() {
	[ $# -ge 7 ] && [ "$6" = -- ] || usage
	local mode=$1 unit=$2 project cwd envfile=$5 git_dir p list
	case "$mode" in pty | pipe) ;; *) usage ;; esac
	check_unit "$unit"
	project=$(resolve_dir "$3")
	cwd=$(resolve_dir "$4")
	within "$cwd" "$project" || die "$cwd is not in the project $project"
	[[ $envfile =~ ^$runtime/agent-box\.[A-Za-z0-9]+$ ]] && [ ! -L "$envfile" ] &&
		[ -f "$envfile" ] && [ "$(stat -c '%u %a' -- "$envfile")" = "$uid 600" ] ||
		die "not an environment file of $user: $envfile"
	shift 6

	local writable=("$project") hidden=() secrets=()
	if as_user grep -qxF -- "$project" "$choice_dir/containers" 2>/dev/null; then
		list=$(policy_paths hiddenPaths)
	else
		list=$(policy_paths hiddenPaths containerPaths)
	fi
	mapfile -t hidden <<<"$list"

	# A linked worktree writes to the main repository's git directory. Git
	# runs as the user, because the repository's configuration is theirs.
	git_dir=$(as_user git -C "$project" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || git_dir=
	if [ -n "$git_dir" ] && ! within "$git_dir" "$project"; then
		git_dir=$(resolve_dir "$git_dir")
		refuse_hidden "$git_dir"
		writable+=("$git_dir")
	fi
	list=$(policy_paths statePaths)
	mapfile -t -O "${#writable[@]}" writable <<<"$list"

	# An empty file system covers secrets.d and only the listed files are bound
	# into it, so secrets that a later activation decrypts do not appear. It
	# must exist now, or a later one would show up in the box.
	as_user mkdir -p -m 0751 -- "$runtime/secrets.d"
	list=$(policy_paths secretFiles)
	while IFS= read -r p; do
		[ -n "$p" ] || continue
		if ! p=$(as_user realpath -e -- "$p" 2>/dev/null); then
			echo "agent-box: a secret file of the policy is missing; its MCP server will find no key" >&2
			continue
		fi
		[[ $p =~ ^$runtime/secrets\.d/[A-Za-z0-9/._@+-]+$ ]] ||
			die "secret file $p is not in $runtime/secrets.d"
		secrets+=("$p")
	done <<<"$list"

	# It must exist to be protected: a project such as ~/.config could hold it.
	as_user mkdir -p -m 0700 -- "$choice_dir" || die "cannot create $choice_dir"

	local bash_bin=$BASH rm_bin record json
	rm_bin=$(type -P rm)
	record=$records/$unit.json
	json=$(jq -cn --arg unit "$unit" --arg user "$user" --arg project "$project" \
		--arg started "$(date -Is)" \
		'{unit: $unit, user: $user, project: $project, grants: [], started: $started}')

	local args=(
		--quiet --collect --wait "--$mode" --expand-environment=no
		--service-type=exec --slice=agents.slice --unit="$unit"
		--description="Agent box for $project"
		--uid="$uid" --gid="$gid"
		# `-`: the last step below needs these paths too, and they can be gone by then.
		-p "WorkingDirectory=-$cwd"
		-p PrivateMounts=yes -p ProtectSystem=strict -p ProtectHome=read-only
		-p NoNewPrivileges=yes
		# Service defaults that do not suit a session: SIGPIPE ignored, and the
		# whole unit stopped after an OOM kill of one process in it.
		-p IgnoreSIGPIPE=no -p OOMPolicy=continue
		-p TimeoutStopSec=10
		-p "TemporaryFileSystem=$runtime/secrets.d:ro"
		-p "ReadOnlyPaths=$choice_dir"
		# systemd owns the record, so it exists exactly as long as the box.
		# `+` runs these as root outside the box, `:` leaves $ alone.
		-p "ExecStartPre=+:$bash_bin -c 'echo \"\$0\" >\"\$1\"' '$json' $record"
		-p "ExecStopPost=+:$rm_bin -f $record $envfile"
	)
	for p in "${writable[@]}"; do [ -z "$p" ] || args+=(-p "ReadWritePaths=-$p"); done
	for p in "${hidden[@]}"; do [ -z "$p" ] || args+=(-p "InaccessiblePaths=\"-$p\""); done
	for p in "${secrets[@]}"; do args+=(-p "BindReadOnlyPaths=-$p"); done

	# The environment travels in a file: unit properties are readable by others.
	exec systemd-run "${args[@]}" -- "$bash_bin" -c \
		'[ -r "$1" ] || exit 1; . "$1"; "$0" -f -- "$1"; shift; exec "$@"' \
		"$rm_bin" "$envfile" "$@"
}

stop() {
	[ $# -eq 1 ] || usage
	check_unit "$1"
	check_owner "$1"
	systemctl stop "$1"
}

# DIR is a writable mount of its own in the box whose main process is PID.
writable_mount() {
	awk -v dir="$2" '$5 == dir { options = $6 } END { exit options !~ /^rw(,|$)/ }' "/proc/$1/mountinfo"
}

grant() {
	[ $# -eq 2 ] || usage
	check_unit "$1"
	check_owner "$1"
	local unit=$1 dir pid record=$records/$1.json new
	dir=$(resolve_dir "$2")
	refuse_hidden "$dir"

	exec 9>"$records/.lock"
	flock 9
	pid=$(systemctl show -P MainPID "$unit")
	# A bind over a mount that the box already has can remove that mount instead,
	# which makes a granted directory, or the project itself, read-only.
	if writable_mount "$pid" "$dir"; then
		echo "agent-box: $dir is already writable in $unit" >&2
		return
	fi
	systemctl bind "$unit" "$dir"
	writable_mount "$pid" "$dir" || die "$dir did not become writable in $unit"
	new=$(jq -c --arg dir "$dir" '.grants |= (. + [$dir] | unique)' "$record")
	printf '%s\n' "$new" >"$records/.new"
	mv -- "$records/.new" "$record"
	# The box may have ended meanwhile, and nothing else would remove the record.
	systemctl is-active --quiet "$unit" || rm -f -- "$record"
	echo "agent-box: $dir is writable in $unit until it ends" >&2
}

cmd=${1:-}
case "$cmd" in
start | grant | stop)
	shift
	"$cmd" "$@"
	;;
*) usage ;;
esac
