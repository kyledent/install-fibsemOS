#!/usr/bin/env bash
# Copy the AutoScript client wheels from the microscope PC (MPC) over SMB,
# with smbclient, from its admin share:
#
#   \\<mpc-host>\C$\Program Files\Thermo Scientific AutoScript\PythonPackages
#
#   bash container/fetch-wheels.sh --host 192.168.0.1 ~/PythonPackages
#   bash container/fetch-wheels.sh --host 192.168.0.1 --user 'DOMAIN\name' ~/PythonPackages
#
# build.sh --wheels-from-mpc runs this for you. Needs smbclient (RHEL/Rocky:
# dnf install samba-client; Debian/Ubuntu: apt install smbclient) and an
# account with administrator rights on the MPC. See docs/containers.md.
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(dirname "$HERE")
DEFAULT_SHARE='C$/Program Files/Thermo Scientific AutoScript/PythonPackages'

usage() {
    cat <<'EOF'
Usage: bash container/fetch-wheels.sh [options] DEST

Copies the AutoScript client wheels from the MPC into the folder DEST.

  --host HOST            the MPC's address (default: config.json's mpc host)
  --user USER            an administrator account on the MPC: a local account
                         such as Administrator, or 'DOMAIN\name'
                         (default: $MPC_USER, else Administrator)
  --auth-file FILE       smbclient credentials file instead of a password
                         prompt (lines: username = ..., password = ...,
                         domain = ...; keep it chmod 600)
  --share PATH           share and folder (default: config.json's
                         wheel_share_template, else
                         'C$/Program Files/Thermo Scientific AutoScript/PythonPackages')
  --no-optional-wheels   only the client, core and logging wheels
  --list                 list the wheels on the MPC and copy nothing

Environment: SMBCLIENT (the command to use), FIBSEM_OS_SMBCLIENT_ARGS (extra
smbclient options, e.g. "-m SMB2" or "--option=client min protocol=NT1").
EOF
}

say() { printf '[fetch-wheels] %s\n' "$*"; }
die() { printf '[fetch-wheels] %s\n' "$*" >&2; exit 1; }
need() { [ $# -ge 2 ] && [ -n "$2" ] || die "$1 needs a value (see --help)."; }

config_value() {
    [ -f "$REPO/config.json" ] || return 0
    sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" "$REPO/config.json" | head -n 1
}

HOST="" USER_NAME=${MPC_USER:-} AUTH="" SHARE="" OPTIONAL=true LIST=false DEST=""
while [ $# -gt 0 ]; do
    case $1 in
        --host)               need "$@"; HOST=$2; shift 2 ;;
        --user)               need "$@"; USER_NAME=$2; shift 2 ;;
        --auth-file)          need "$@"; AUTH=$2; shift 2 ;;
        --share)              need "$@"; SHARE=$2; shift 2 ;;
        --no-optional-wheels) OPTIONAL=false; shift ;;
        --list)               LIST=true; shift ;;
        -h|--help)            usage; exit 0 ;;
        -*)                   die "Unknown option: $1 (see --help)." ;;
        *)  [ -z "$DEST" ] || die "Give one destination folder, not '$DEST' and '$1'."
            DEST=$1; shift ;;
    esac
done

SMBCLIENT=${SMBCLIENT:-$(command -v smbclient || true)}
[ -n "$SMBCLIENT" ] ||
    die "smbclient is not installed. RHEL/Rocky: sudo dnf install samba-client. Debian/Ubuntu: sudo apt install smbclient."

HOST=${HOST:-$(config_value host)}
[ -n "$HOST" ] || die "Which MPC? Give --host (or set mpc.host in config.json)."
$LIST || [ -n "$DEST" ] || die "Give the folder to copy the wheels into (see --help)."
if [ -n "$AUTH" ]; then
    [ -r "$AUTH" ] || die "Cannot read $AUTH"
fi

# The share path, from config.json's \\{host}\C$\... template if there is one:
# backslashes become slashes, and the \\host part goes.
if [ -z "$SHARE" ]; then
    SHARE=$(config_value wheel_share_template | sed 's/\\\+/\//g')
    SHARE=${SHARE#/}; SHARE=${SHARE#/}
    case $SHARE in */*) SHARE=${SHARE#*/} ;; *) SHARE="" ;; esac
    SHARE=${SHARE:-$DEFAULT_SHARE}
fi
SHARE=${SHARE//\\//}
SHARE_NAME=${SHARE%%/*}
SHARE_DIR=${SHARE#"$SHARE_NAME"}
SHARE_DIR=${SHARE_DIR#/}

# Fail in seconds, not minutes, when the MPC is off or unreachable.
if ! timeout 5 bash -c "exec 3<>/dev/tcp/$HOST/445" 2>/dev/null; then
    die "Cannot reach $HOST on TCP 445 (SMB). Is the MPC on, and is this computer on its network?"
fi

opts=()
if [ -n "$AUTH" ]; then
    opts+=(-A "$AUTH")
else
    opts+=(-U "${USER_NAME:-Administrator}")
fi
if [ -n "${FIBSEM_OS_SMBCLIENT_ARGS:-}" ]; then
    read -r -a extra <<<"$FIBSEM_OS_SMBCLIENT_ARGS"
    opts+=("${extra[@]}")
fi

if $OPTIONAL; then
    masks='*.whl'
else
    masks='autoscript_sdb_microscope_client-*.whl autoscript_core-*.whl thermoscientific_logging-*.whl'
fi

commands=""
[ -n "$SHARE_DIR" ] && commands="cd \"$SHARE_DIR\"; "
if $LIST; then
    commands+="ls *.whl"
else
    mkdir -p "$DEST"
    DEST=$(cd "$DEST" && pwd)
    commands+="lcd \"$DEST\"; prompt off; recurse off; mget $masks"
fi

say "//$HOST/$SHARE_NAME/$SHARE_DIR"
log=$(mktemp "${TMPDIR:-/tmp}/fetch-wheels.XXXXXX")
trap 'rm -f "$log"' EXIT
status=0
"$SMBCLIENT" "//$HOST/$SHARE_NAME" "${opts[@]}" -c "$commands" 2>&1 | tee "$log" || status=$?

hint=""
case $(cat "$log") in
    *NT_STATUS_LOGON_FAILURE*)
        hint="Wrong user name or password. A domain account is given as 'DOMAIN\\name'." ;;
    *NT_STATUS_ACCESS_DENIED*)
        hint="The account is not an administrator on the MPC. Local accounts other than the built-in Administrator are also refused over the network by Windows' UAC unless the MPC allows it (LocalAccountTokenFilterPolicy); see docs/share-access.md." ;;
    *NT_STATUS_BAD_NETWORK_NAME*)
        hint="The MPC has no share called $SHARE_NAME. Admin shares may be turned off; ask whoever manages the MPC, or copy the wheels by USB stick." ;;
    *NT_STATUS_OBJECT_NAME_NOT_FOUND*|*NT_STATUS_OBJECT_PATH_NOT_FOUND*)
        hint="No folder $SHARE_DIR on the MPC. Is AutoScript installed there? Give the right path with --share." ;;
    *NT_STATUS_CONNECTION_DISCONNECTED*|*NT_STATUS_INVALID_NETWORK_RESPONSE*|*protocol\ negotiation\ failed*)
        hint="The MPC and smbclient share no SMB version. Try FIBSEM_OS_SMBCLIENT_ARGS='--option=client min protocol=NT1' (old Windows only)." ;;
esac
if [ -n "$hint" ]; then
    die "$hint"
fi
[ "$status" -eq 0 ] || die "smbclient failed (exit $status)."
$LIST && exit 0

compgen -G "$DEST/autoscript_sdb_microscope_client-*.whl" >/dev/null ||
    die "No autoscript_sdb_microscope_client-*.whl was copied. Check the folder with --list."
say "Copied to $DEST:"
for whl in "$DEST"/*.whl; do say "  $(basename "$whl")"; done
