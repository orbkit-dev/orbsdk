# The Linux computer that builds the SDK's archive: what README.md names, and nix for the host tools of Mesa and .NET.
FROM ubuntu:24.04
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      ca-certificates cmake curl file g++ git glslang-tools lftp libxml2 meson netcat-openbsd ninja-build nix-bin patch pkg-config \
      python3 rsync xz-utils zsh zstd \
  && rm -rf /var/lib/apt/lists/*
# One user and no daemon. A container may not make the namespaces of nix's sandbox.
RUN mkdir -p /etc/nix && printf 'experimental-features = nix-command flakes\nbuild-users-group =\nsandbox = false\nfilter-syscalls = false\n' > /etc/nix/nix.conf
WORKDIR /work
