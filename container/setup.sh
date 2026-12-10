#!/bin/sh
# Set up the fibsemOS image. Both recipes run this, as root, inside the image
# being built: fibsem-os.def's %post (Apptainer) and the Dockerfile's RUN.
# build.sh stages everything it uses into /opt/fibsem-os (see image_setup.py).
set -eu
export DEBIAN_FRONTEND=noninteractive PIP_ROOT_USER_ACTION=ignore
cd /opt/fibsem-os

# Libraries the pip Qt wheels (PyQt5 / PySide6), OpenCV and vispy load at run
# time but do not bundle. Mesa provides OpenGL: through /dev/dri on Linux,
# through /dev/dxg (its d3d12 driver) under WSL, or in software (llvmpipe).
apt-get update
apt-get install -y --no-install-recommends \
    ca-certificates fonts-dejavu-core fontconfig \
    libgl1 libegl1 libglx-mesa0 libgl1-mesa-dri libopengl0 \
    libglib2.0-0 libdbus-1-3 libfontconfig1 libfreetype6 \
    libx11-6 libx11-xcb1 libxext6 libxrender1 libxi6 libxkbcommon0 \
    libxkbcommon-x11-0 libxcb1 libxcb-cursor0 libxcb-icccm4 libxcb-image0 \
    libxcb-keysyms1 libxcb-randr0 libxcb-render0 libxcb-render-util0 \
    libxcb-shape0 libxcb-shm0 libxcb-sync1 libxcb-xfixes0 libxcb-xinerama0 \
    libxcb-xkb1 libxcb-glx0 libxcb-util1 libsm6 libice6 \
    libnss3 libxcomposite1 libxdamage1 libxrandr2 libxtst6 libasound2
rm -rf /var/lib/apt/lists/*

# Qt's D-Bus library aborts the program if there is no machine id.
python -c "import uuid; print(uuid.uuid4().hex)" > /etc/machine-id
mkdir -p /var/lib/dbus
ln -sf /etc/machine-id /var/lib/dbus/machine-id

# fibsemOS, the collections shim, the AutoScript client, and (for fibsemOS
# 0.5.x, which writes into its package folder) links to /fibsem-state.
python -m pip install --no-cache-dir --upgrade pip
python tools/image_setup.py

# Short names on PATH for the repository's tools.
for pair in verify:verify.py poll:test_autoscript_poll.py \
            compat:check_autoscript_compat.py launch:launch.py; do
    name=${pair%%:*}; script=${pair#*:}
    printf '#!/bin/sh\nexec python /opt/fibsem-os/tools/%s "$@"\n' "$script" \
        > "/usr/local/bin/fibsem-$name"
    chmod 755 "/usr/local/bin/fibsem-$name"
done

# What `apptainer run` and `docker run` start: the image's commands, or
# AutoLamella (with any fibsemOS options, e.g. --quickstart) by default.
cat > /usr/local/bin/fibsem-os-run <<'EOF'
#!/bin/sh
case "${1:-}" in
    verify|poll|compat) cmd=$1; shift; exec "fibsem-$cmd" "$@" ;;
    launch) shift; exec fibsem-launch "$@" ;;
    shell)  shift; exec /bin/bash "$@" ;;
    *)      exec fibsem-launch "$@" ;;
esac
EOF
chmod 755 /usr/local/bin/fibsem-os-run
