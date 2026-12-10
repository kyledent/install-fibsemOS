# fibsemOS (with AutoLamella and, optionally, the AutoScript client) as a
# Docker image. Build it with build.sh, not directly: build.sh stages the
# files this needs into payload/ beside a copy of this file.
#
#   bash container/build.sh --engine docker --wheels /path/to/PythonPackages
#
# The work is done by setup.sh and image_setup.py, which fibsem-os.def runs
# too, so the two images are built the same way.
#
# The image contains whatever AutoScript wheels it was built with. AutoScript
# is licensed software: do not push such an image to a public registry.

ARG PYTHON_VERSION=3.11
FROM python:${PYTHON_VERSION}-slim-bookworm

# The staged files are mounted, not COPYed: a COPY layer would keep the wheel
# files in the image even after setup.sh deletes them. (Needs BuildKit, the
# default since Docker 23.)
RUN --mount=type=bind,source=payload,target=/tmp/payload \
    cp -r /tmp/payload /opt/fibsem-os && sh /opt/fibsem-os/tools/setup.sh

ENV PYTHONNOUSERSITE=1 \
    QT_QPA_PLATFORM=xcb \
    FIBSEM_OS_CONTAINER=1 \
    FIBSEM_HOME=/fibsem-state

LABEL org.opencontainers.image.title="fibsemOS" \
      org.opencontainers.image.source="https://github.com/kyledent/install-fibsemOS"

# AutoLamella by default; also verify, poll, compat, launch, shell.
ENTRYPOINT ["fibsem-os-run"]
