#!/usr/bin/env bash
# Build the fibsemOS Apptainer image for a Linux workstation.
#
#   bash apptainer/build.sh --wheels /path/to/PythonPackages
#   bash apptainer/build.sh --skip-autoscript
#
# Run with --help for every option. Needs Apptainer 1.2+ (or SingularityCE
# 4+) and internet access; no root, and no Python on the host.
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(dirname "$HERE")

usage() {
    cat <<'EOF'
Usage: bash apptainer/build.sh (--wheels DIR | --skip-autoscript) [options]

AutoScript client (one of these is required):
  --wheels DIR            folder holding the AutoScript client wheels
                          (AutoScript's PythonPackages folder, or a copy)
  --skip-autoscript       build without AutoScript (simulator only)
  --no-optional-wheels    leave out autoscript_toolkit and the client tests

fibsemOS:
  --fibsem-version V      PyPI release, or "latest" (default: config.json, else 0.5.3)
  --extras LIST           pip extras, comma separated (default: ui)
  --from-source [REF]     fibsem-os from GitHub at a tag, branch or commit
                          (default ref: config.json's source_ref, else main)
  --constraints FILE      pip constraints file, e.g. a pip freeze of a working install
  --python X.Y            Python version (default: config.json, else 3.11)

Image:
  --mpc-host HOST         microscope PC address the tools default to
                          (default: config.json, else 192.168.0.1)
  -o, --output FILE       where to write the image (default: apptainer/fibsem-os.sif)
  --force                 overwrite an existing image

Environment: APPTAINER (the apptainer/singularity command to use),
APPTAINER_TMPDIR and APPTAINER_CACHEDIR (several GB free needed).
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
VERSION="" EXTRAS="" FROM_SOURCE="" FROM_SOURCE_SET=false CONSTRAINTS=""
PYVER="" MPC_HOST="" OUTPUT="$HERE/fibsem-os.sif" FORCE=false

need() { [ $# -ge 2 ] && [ -n "$2" ] || die "$1 needs a value (see --help)."; }

while [ $# -gt 0 ]; do
    case $1 in
        --wheels)             need "$@"; WHEELS=$2; shift 2 ;;
        --skip-autoscript)    SKIP_AUTOSCRIPT=true; shift ;;
        --no-optional-wheels) OPTIONAL=false; shift ;;
        --fibsem-version)     need "$@"; VERSION=$2; shift 2 ;;
        --extras)             need "$@"; EXTRAS=$2; shift 2 ;;
        --from-source)
            FROM_SOURCE_SET=true
            if [ $# -ge 2 ] && [ "${2#-}" = "$2" ]; then FROM_SOURCE=$2; shift 2; else shift; fi ;;
        --constraints)        need "$@"; CONSTRAINTS=$2; shift 2 ;;
        --python)             need "$@"; PYVER=$2; shift 2 ;;
        --mpc-host)           need "$@"; MPC_HOST=$2; shift 2 ;;
        -o|--output)          need "$@"; OUTPUT=$2; shift 2 ;;
        --force)              FORCE=true; shift ;;
        -h|--help)            usage; exit 0 ;;
        *)                    die "Unknown option: $1 (see --help)." ;;
    esac
done

# --- checks -----------------------------------------------------------------
APPTAINER=${APPTAINER:-$(command -v apptainer || command -v singularity || true)}
[ -n "$APPTAINER" ] || die "Apptainer is not installed (https://apptainer.org/docs/admin/main/installation.html)."
"$APPTAINER" build --help 2>&1 | grep -q -- '--build-arg' ||
    die "$("$APPTAINER" --version) is too old: build.sh needs Apptainer 1.2+ or SingularityCE 4+."

if [ -n "$WHEELS" ] && $SKIP_AUTOSCRIPT; then
    die "Give --wheels or --skip-autoscript, not both."
fi
if [ -z "$WHEELS" ] && ! $SKIP_AUTOSCRIPT; then
    die "Where are the AutoScript client wheels? Give --wheels DIR (see docs/apptainer.md), or --skip-autoscript."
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

mkdir -p "$(dirname "$OUTPUT")"
OUTPUT="$(cd "$(dirname "$OUTPUT")" && pwd)/$(basename "$OUTPUT")"
if [ -e "$OUTPUT" ] && ! $FORCE; then
    die "$OUTPUT already exists. Add --force to replace it."
fi

# --- stage what the definition file copies in ---------------------------------
STAGE=$(mktemp -d "${TMPDIR:-/tmp}/fibsem-os-build.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT
PAYLOAD="$STAGE/payload"
mkdir -p "$PAYLOAD/tools" "$PAYLOAD/shim" "$PAYLOAD/wheels"

cp "$REPO/_common.py" "$REPO/verify.py" "$REPO/launch.py" \
   "$REPO/test_autoscript_poll.py" "$REPO/check_autoscript_compat.py" "$PAYLOAD/tools/"
cp "$HERE/image_setup.py" "$HERE/fibsem_os_state.py" "$PAYLOAD/tools/"
cp "$REPO/shim/sitecustomize.py" "$PAYLOAD/shim/"
[ -f "$REPO/config.json" ] && cp "$REPO/config.json" "$PAYLOAD/tools/config.json"
[ -n "$CONSTRAINTS" ] && cp "$CONSTRAINTS" "$PAYLOAD/constraints.txt"
if [ -n "$WHEELS" ]; then
    cp "$WHEELS"/*.whl "$PAYLOAD/wheels/"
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
  "mpc_host": $(json_str "$MPC_HOST")
}
EOF
cp "$HERE/fibsem-os.def" "$STAGE/fibsem-os.def"

# --- build ----------------------------------------------------------------------
say "Python $PYVER, writing $OUTPUT"
FORCE_FLAG=()
$FORCE && FORCE_FLAG=(--force)
(cd "$STAGE" && "$APPTAINER" build "${FORCE_FLAG[@]}" \
    --build-arg "PYTHON_VERSION=$PYVER" "$OUTPUT" fibsem-os.def)

say "Built $OUTPUT"
if [ -n "$WHEELS" ]; then
    warn "This image contains the AutoScript client, which is licensed software."
    warn "Keep it on your own systems; do not push it to a public registry."
fi
say "Run it with: $HERE/fibsem-os verify"
