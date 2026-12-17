# Ubuntu 24.04 image that sets up and builds Loop with run-on-linux.sh.
# Run it with --privileged (the simulator tool uses user namespaces) and a volume on /home/builder, so the 30 GB of
# downloads and toolchain survive between runs. See README.md, "Option C: Docker".
FROM ubuntu:24.04
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update -qq && apt-get install -y -qq sudo git curl ca-certificates python3 && rm -rf /var/lib/apt/lists/* \
 && useradd -m -s /bin/bash builder && echo 'builder ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/builder
COPY --chown=builder . /opt/loop-linux-build
USER builder
WORKDIR /opt/loop-linux-build
CMD ["./run-on-linux.sh"]
