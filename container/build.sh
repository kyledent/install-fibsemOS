#!/usr/bin/env bash
# Build the fibsemOS container image, with Apptainer (default) or Docker.
#
#   bash container/build.sh --wheels /path/to/PythonPackages
#   bash container/build.sh --wheels-from-mpc 192.168.0.1
#   bash container/build.sh --engine docker --skip-autoscript
#
# Run with --help for every option. Needs Apptainer 1.2+ (or SingularityCE
# 4+) or Docker 23+, and internet access; no root, and no Python on the host.
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(dirname "$HERE")

usage() {
    cat <<'EOF'
Usage: bash container/build.sh (--wheels DIR | --wheels-from-mpc [HOST] |
                               --skip-autoscript) [options]

AutoScript client (one of these is required):
  --wheels DIR            folder holding the AutoScript client wheels
                          (AutoScript's PythonPackages folder, or a copy)
  --wheels-from-mpc [HOST]
                          copy them from the MPC's C$ share with smbclient
                          (default HOST: --mpc-host, else config.json). They
                          are kept only for the build
  --mpc-user USER         with --wheels-from-mpc: an administrator account on
                          the MPC, e.g. Administrator or 'DOMAIN\name'
  --smb-auth FILE         with --wheels-from-mpc: an smbclient credentials
                          file, instead of a password prompt
  --skip-autoscript       build without AutoScript (simulator only)
  --no-optional-wheels    leave out autoscript_toolkit and the client tests

fibsemOS:
  --fibsem-version V      PyPI release, or "latest" (default: config.json, else 0.5.3)
  --extras LIST           pip extras, comma separated (default: ui)
  --from-source [REF]     fibsem-os from GitHub at a tag, branch or commit
                          (default ref: config.json's source_ref, else main)
  --constraints FILE      pip constraints file, e.g. a pip freeze of a working install
  --python X.Y            Python version (default: config.json, else 3.11)

Adaptive Milling (Adaptive Polishing plugin, included by default):
  --no-adaptive-milling   leave out the plugin and PyTorch (~1 GB smaller)
  --adaptive-milling-version V
                          adaptive-milling release, or "latest" (default: config.json, else 0.4.2)
  --torch-backend B       PyTorch build: cpu (default), cu126, cu128 or pypi
  --skip-model            leave out the segmentation model (171 MB)

Image:
  --engine ENGINE         apptainer (default) or docker
  --mpc-host HOST         microscope PC address the tools default to
                          (default: the --wheels-from-mpc host, else config.json)
  -o, --output FILE       apptainer: the .sif to write (default: container/fibsem-os.sif)
                          docker: also save the image to this .tar (docker load -i)
  -t, --tag NAME          docker: image name (default: fibsem-os:latest)
  --force                 apptainer: overwrite an existing .sif
  --work-dir DIR          build space: temporary files, Apptainer's build
                          folder and download cache go under DIR/fibsem-os
                          (default: $FIBSEM_OS_WORK_DIR, else /scratch/$USER
                          if it exists, else /tmp and ~/.apptainer)

Environment: APPTAINER / DOCKER (the command to use), FIBSEM_OS_WORK_DIR (as
--work-dir). APPTAINER_TMPDIR, APPTAINER_CACHEDIR and PROOT_TMP_DIR, if set,
win over the work folder. An Apptainer build needs about 5 GB free.
EOF
}

say()  { printf '[build] %s\n' "$*"; }
warn() { printf '[build] WARNING: %s\n' "$*" >&2; }
die()  { printf '[build] %s\n' "$*" >&2; exit 1; }

json_str() {
    # A JSON string, or null for an empty value.
    if [ -z "$1" ]; then printf 'null'; return; fi
    local s=${1//\\/\\\\}
    s=${s//\"/\\\"}
    printf '"%s"' "$s"
}

config_value() {
    # A top-level string from config.json (sed, so the host needs no Python).
    [ -f "$REPO/config.json" ] || return 0
    sed -n "s/.*\"$1\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" "$REPO/config.json" | head -n 1
}

WHEELS="" SKIP_AUTOSCRIPT=false OPTIONAL=true
FROM_MPC=false FROM_MPC_HOST="" MPC_USER_ARG="" SMB_AUTH=""
VERSION="" EXTRAS="" FROM_SOURCE="" FROM_SOURCE_SET=false CONSTRAINTS=""
PYVER="" MPC_HOST="" ENGINE=apptainer OUTPUT="" TAG="fibsem-os:latest" FORCE=false
WORK_DIR=${FIBSEM_OS_WORK_DIR:-}
AM_INSTALL="" AM_VERSION="" TORCH_BACKEND="" SKIP_MODEL=false

need() { [ $# -ge 2 ] && [ -n "$2" ] || die "$1 needs a value (see --help)."; }

while [ $# -gt 0 ]; do
    case $1 in
        --wheels)             need "$@"; WHEELS=$2; shift 2 ;;
        --skip-autoscript)    SKIP_AUTOSCRIPT=true; shift ;;
        --wheels-from-mpc)
            FROM_MPC=true
            if [ $# -ge 2 ] && [ "${2#-}" = "$2" ]; then FROM_MPC_HOST=$2; shift 2; else shift; fi ;;
        --mpc-user)           need "$@"; MPC_USER_ARG=$2; shift 2 ;;
        --smb-auth)           need "$@"; SMB_AUTH=$2; shift 2 ;;
        --no-optional-wheels) OPTIONAL=false; shift ;;
        --fibsem-version)     need "$@"; VERSION=$2; shift 2 ;;
        --extras)             need "$@"; EXTRAS=$2; shift 2 ;;
        --from-source)
            FROM_SOURCE_SET=true
            if [ $# -ge 2 ] && [ "${2#-}" = "$2" ]; then FROM_SOURCE=$2; shift 2; else shift; fi ;;
        --constraints)        need "$@"; CONSTRAINTS=$2; shift 2 ;;
        --python)             need "$@"; PYVER=$2; shift 2 ;;
        --engine)             need "$@"; ENGINE=$2; shift 2 ;;
        --mpc-host)           need "$@"; MPC_HOST=$2; shift 2 ;;
        -o|--output)          need "$@"; OUTPUT=$2; shift 2 ;;
        -t|--tag)             need "$@"; TAG=$2; shift 2 ;;
        --force)              FORCE=true; shift ;;
        --work-dir)           need "$@"; WORK_DIR=$2; shift 2 ;;
        --no-adaptive-milling) AM_INSTALL=false; shift ;;
        --adaptive-milling-version) need "$@"; AM_VERSION=$2; shift 2 ;;
        --torch-backend)      need "$@"; TORCH_BACKEND=$2; shift 2 ;;
        --skip-model)         SKIP_MODEL=true; shift ;;
        -h|--help)            usage; exit 0 ;;
        *)                    die "Unknown option: $1 (see --help)." ;;
    esac
done

# --- checks -----------------------------------------------------------------
case $ENGINE in
    apptainer)
        APPTAINER=${APPTAINER:-$(command -v apptainer || command -v singularity || true)}
        [ -n "$APPTAINER" ] || die "Apptainer is not installed (https://apptainer.org/docs/admin/main/installation.html), or use --engine docker."
        # Not "| grep -q": grep stops reading at the first match, apptainer
        # then fails writing to the closed pipe, and pipefail fails the test.
        build_help=$("$APPTAINER" build --help 2>&1 || true)
        [[ $build_help == *--build-arg* ]] ||
            die "$("$APPTAINER" --version) is too old: build.sh needs Apptainer 1.2+ or SingularityCE 4+."
        OUTPUT=${OUTPUT:-$HERE/fibsem-os.sif} ;;
    docker)
        DOCKER=${DOCKER:-$(command -v docker || command -v podman || true)}
        [ -n "$DOCKER" ] || die "Docker is not installed, or use --engine apptainer."
        "$DOCKER" info >/dev/null 2>&1 ||
            die "Cannot talk to the Docker daemon. Is it running, and are you allowed to use it?" ;;
    *)  die "--engine must be apptainer or docker, not $ENGINE." ;;
esac

sources=0
[ -n "$WHEELS" ] && sources=$((sources + 1))
$FROM_MPC && sources=$((sources + 1))
$SKIP_AUTOSCRIPT && sources=$((sources + 1))
[ "$sources" -le 1 ] || die "Give one of --wheels, --wheels-from-mpc and --skip-autoscript."
[ "$sources" -eq 1 ] ||
    die "Where are the AutoScript client wheels? Give --wheels DIR or --wheels-from-mpc HOST (see docs/containers.md), or --skip-autoscript."
if ! $FROM_MPC && { [ -n "$MPC_USER_ARG" ] || [ -n "$SMB_AUTH" ]; }; then
    die "--mpc-user and --smb-auth go with --wheels-from-mpc."
fi
if $FROM_MPC; then
    FROM_MPC_HOST=${FROM_MPC_HOST:-${MPC_HOST:-$(config_value host)}}
    [ -n "$FROM_MPC_HOST" ] || die "Which MPC? Give --wheels-from-mpc HOST."
    MPC_HOST=${MPC_HOST:-$FROM_MPC_HOST}
    command -v "${SMBCLIENT:-smbclient}" >/dev/null ||
        die "smbclient is not installed. RHEL/Rocky: sudo dnf install samba-client. Debian/Ubuntu: sudo apt install smbclient."
    [ -z "$SMB_AUTH" ] || [ -r "$SMB_AUTH" ] || die "Cannot read $SMB_AUTH"
fi
if [ -n "$WHEELS" ]; then
    [ -d "$WHEELS" ] || die "No such folder: $WHEELS"
    compgen -G "$WHEELS/autoscript_sdb_microscope_client-*.whl" >/dev/null ||
        die "No autoscript_sdb_microscope_client-*.whl in $WHEELS"
fi
if $FROM_SOURCE_SET && [ -n "$VERSION" ]; then
    die "Give --fibsem-version or --from-source, not both."
fi
if [ -n "$CONSTRAINTS" ] && [ ! -f "$CONSTRAINTS" ]; then
    die "No such file: $CONSTRAINTS"
fi

PYVER=${PYVER:-$(config_value python_version)}
PYVER=${PYVER:-3.11}

if [ -n "$OUTPUT" ]; then
    mkdir -p "$(dirname "$OUTPUT")"
    OUTPUT="$(cd "$(dirname "$OUTPUT")" && pwd)/$(basename "$OUTPUT")"
    if [ "$ENGINE" = apptainer ] && [ -e "$OUTPUT" ] && ! $FORCE; then
        die "$OUTPUT already exists. Add --force to replace it."
    fi
fi

# --- build space ------------------------------------------------------------------
# Many sites keep big temporary files on a local scratch disk, not /tmp or
# home. Everything large goes under one folder there.
user=${USER:-$(id -un)}
if [ -z "$WORK_DIR" ] && [ -d "/scratch/$user" ] && [ -w "/scratch/$user" ]; then
    WORK_DIR=/scratch/$user
fi
if [ -n "$WORK_DIR" ]; then
    [ -d "$WORK_DIR" ] || die "No such folder: $WORK_DIR"
    WORK=$(cd "$WORK_DIR" && pwd)/fibsem-os
    mkdir -p "$WORK/tmp" "$WORK/cache" || die "Cannot write to $WORK"
    export TMPDIR="$WORK/tmp"
    export APPTAINER_TMPDIR=${APPTAINER_TMPDIR:-$WORK/tmp}
    export APPTAINER_CACHEDIR=${APPTAINER_CACHEDIR:-$WORK/cache}
    say "Build space: $WORK ($(df -h "$WORK" | awk 'NR==2 {print $4}') free)"
fi

# --- stage what the recipes copy in ---------------------------------------------
STAGE=$(mktemp -d "${TMPDIR:-/tmp}/fibsem-os-build.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT
PAYLOAD="$STAGE/payload"
mkdir -p "$PAYLOAD/tools" "$PAYLOAD/shim" "$PAYLOAD/wheels"

cp "$REPO/_common.py" "$REPO/verify.py" "$REPO/launch.py" \
   "$REPO/test_autoscript_poll.py" "$REPO/check_autoscript_compat.py" "$PAYLOAD/tools/"
cp "$HERE/setup.sh" "$HERE/image_setup.py" "$HERE/fibsem_os_state.py" "$PAYLOAD/tools/"
cp "$REPO/shim/sitecustomize.py" "$PAYLOAD/shim/"
[ -f "$REPO/config.json" ] && cp "$REPO/config.json" "$PAYLOAD/tools/config.json"
[ -n "$CONSTRAINTS" ] && cp "$CONSTRAINTS" "$PAYLOAD/constraints.txt"
if [ -n "$WHEELS" ]; then
    cp "$WHEELS"/*.whl "$PAYLOAD/wheels/"
elif $FROM_MPC; then
    fetch=(--host "$FROM_MPC_HOST")
    [ -n "$MPC_USER_ARG" ] && fetch+=(--user "$MPC_USER_ARG")
    [ -n "$SMB_AUTH" ] && fetch+=(--auth-file "$SMB_AUTH")
    $OPTIONAL || fetch+=(--no-optional-wheels)
    say "Copying the AutoScript client wheels from $FROM_MPC_HOST"
    bash "$HERE/fetch-wheels.sh" "${fetch[@]}" "$PAYLOAD/wheels"
fi

if $FROM_SOURCE_SET; then
    FROM_SOURCE_JSON=$( [ -n "$FROM_SOURCE" ] && json_str "$FROM_SOURCE" || printf 'true' )
else
    FROM_SOURCE_JSON=null
fi
cat > "$PAYLOAD/build.json" <<EOF
{
  "fibsem_version": $(json_str "$VERSION"),
  "extras": $(json_str "$EXTRAS"),
  "from_source": $FROM_SOURCE_JSON,
  "skip_autoscript": $SKIP_AUTOSCRIPT,
  "optional_wheels": $OPTIONAL,
  "mpc_host": $(json_str "$MPC_HOST"),
  "adaptive_milling": ${AM_INSTALL:-null},
  "adaptive_milling_version": $(json_str "$AM_VERSION"),
  "torch_backend": $(json_str "$TORCH_BACKEND"),
  "skip_model": $SKIP_MODEL
}
EOF

# --- build ----------------------------------------------------------------------
can_exec_in() {
    # Can programs run from this folder? (False on noexec mounts.)
    local dir=$1 probe
    mkdir -p "$dir" 2>/dev/null || return 1
    probe=$(mktemp "$dir/.exec-probe.XXXXXX" 2>/dev/null) || return 1
    printf '#!/bin/sh\nexit 0\n' > "$probe"
    chmod +x "$probe"
    "$probe" 2>/dev/null
    local ok=$?
    rm -f "$probe"
    return $ok
}

if [ "$ENGINE" = apptainer ]; then
    cp "$HERE/fibsem-os.def" "$STAGE/fibsem-os.def"
    # Without fakeroot or a subuid entry, Apptainer builds through proot,
    # which runs a helper from PROOT_TMP_DIR, else /tmp (whatever TMPDIR
    # says). Where /tmp is mounted noexec the build fails at the very end,
    # so use the work folder, or another folder that allows it.
    if [ -z "${PROOT_TMP_DIR:-}" ]; then
        candidates=()
        [ -n "${WORK:-}" ] && candidates+=("$WORK/proot")
        if ! can_exec_in /tmp; then
            [ -n "${APPTAINER_TMPDIR:-}" ] && candidates+=("$APPTAINER_TMPDIR")
            [ -n "${XDG_RUNTIME_DIR:-}" ] && candidates+=("$XDG_RUNTIME_DIR/fibsem-os-proot")
            candidates+=("$HOME/.cache/fibsem-os-proot")
        fi
        for dir in ${candidates[@]+"${candidates[@]}"}; do
            if can_exec_in "$dir"; then
                export PROOT_TMP_DIR=$dir
                break
            fi
        done
        if [ -z "${PROOT_TMP_DIR:-}" ] && ! can_exec_in /tmp; then
            warn "/tmp does not allow running programs. If the build fails at 'Creating SIF file', set PROOT_TMP_DIR to a folder that does."
        fi
    fi
    say "Apptainer, Python $PYVER, writing $OUTPUT"
    FORCE_FLAG=()
    $FORCE && FORCE_FLAG=(--force)
    (cd "$STAGE" && "$APPTAINER" build "${FORCE_FLAG[@]}" \
        --build-arg "PYTHON_VERSION=$PYVER" "$OUTPUT" fibsem-os.def)
    say "Built $OUTPUT"
    RUN_HINT="$HERE/fibsem-os verify"
else
    cp "$HERE/Dockerfile" "$STAGE/Dockerfile"
    say "Docker, Python $PYVER, image $TAG"
    DOCKER_BUILDKIT=1 "$DOCKER" build --build-arg "PYTHON_VERSION=$PYVER" \
        -t "$TAG" -f "$STAGE/Dockerfile" "$STAGE"
    say "Built image $TAG"
    if [ -n "$OUTPUT" ]; then
        say "Saving it to $OUTPUT (load it elsewhere with: docker load -i FILE)"
        "$DOCKER" save -o "$OUTPUT" "$TAG"
    fi
    RUN_HINT="FIBSEM_OS_IMAGE=$TAG $HERE/fibsem-os-docker verify"
fi

if ! $SKIP_AUTOSCRIPT; then
    warn "This image contains the AutoScript client, which is licensed software."
    warn "Keep it on your own systems; do not push it to a public registry."
fi
say "Check it with: $RUN_HINT"
