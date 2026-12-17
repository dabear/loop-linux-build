# Ubuntu 26.04 image that sets up and builds Loop with run-on-linux.sh.
# Run it with --privileged (the simulator tool uses user namespaces) and a volume on /home/builder, so the 30 GB of
# downloads and toolchain survive between runs. build-in-docker.sh does both; see README.md, "Option D".
# 26.04, not 24.04: xtool needs libimobiledevice 1.4.0 or newer.
# Pinned by digest (docs/VERSIONS.md); ubuntu:26.04 on 2026-12-17.
FROM ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd
# Ubuntu's snapshot archive at this moment: apt installs exactly the package versions verified then.
ARG APT_SNAPSHOT=20261217T120000Z
ENV DEBIAN_FRONTEND=noninteractive
# The packages setup-linux.sh installs, baked in so a new container does not download them again.
# IPv4 for apt: on some networks IPv6 to Ubuntu's archive is many times slower.
RUN echo 'Acquire::ForceIPv4 "true";' > /etc/apt/apt.conf.d/99force-ipv4 \
 && apt-get update -qq && apt-get install -y -qq ca-certificates \
 && echo "APT::Snapshot \"$APT_SNAPSHOT\";" > /etc/apt/apt.conf.d/50snapshot \
 && apt-get update -qq && apt-get install -y -qq sudo git curl ca-certificates python3 python3-venv python3-dev \
    libssl3t64 libvulkan1 mesa-vulkan-drivers zip unzip openssl rsync build-essential clang librsvg2-bin poppler-utils \
    libheif-examples libimobiledevice-dev libssl-dev libxml2-16 liblzma-dev zlib1g-dev libcurl4-openssl-dev \
    libsqlite3-dev uuid-dev libncurses-dev usbmuxd libimobiledevice-utils && rm -rf /var/lib/apt/lists/* \
 && useradd -m -s /bin/bash builder && echo 'builder ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/builder
# Only what runs in the container: the scripts and tools/. GitHub Actions tags the image it pushes to GitHub Container
# Registry with a hash of exactly these files and this Dockerfile (.github/scripts/loop-image.sh): keep them in step.
COPY --chown=builder *.sh /opt/loop-linux-build/
COPY --chown=builder tools /opt/loop-linux-build/tools
USER builder
WORKDIR /opt/loop-linux-build
CMD ["./run-on-linux.sh"]
