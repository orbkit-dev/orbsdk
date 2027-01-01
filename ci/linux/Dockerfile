# The Linux computer that builds the SDK's archive: what README.md names, and nix for the host tools of Mesa and .NET.
FROM ubuntu:24.04
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      ca-certificates cmake curl file g++ git glslang-tools lftp libxml2 meson netcat-openbsd ninja-build patch pkg-config \
      python3 rsync xz-utils zsh zstd \
  && rm -rf /var/lib/apt/lists/*
# One user and no daemon. A container may not make the namespaces of nix's sandbox.
RUN mkdir -p /etc/nix && printf 'experimental-features = nix-command flakes\nbuild-users-group =\nsandbox = false\nfilter-syscalls = false\n' > /etc/nix/nix.conf
# Nix's own build: Ubuntu's 2.18.1 crashes on GitHub's runners. The version is the one that the action for macOS installs; doc-55.
RUN set -e; case "$(uname -m)" in \
      aarch64) sum=ca50328973f037ebb2be99c06929b460c225360d400a41c7d31ea005138333ec ;; \
      x86_64)  sum=f2e2db957cdd61d1553e1080e984044413cf46c714ce06ba2e2cc9b84297e678 ;; \
    esac; n="nix-2.36.1-$(uname -m)-linux"; cd /tmp; \
    curl -fsSLO --retry 5 "https://releases.nixos.org/nix/nix-2.36.1/${n}.tar.xz"; echo "${sum}  ${n}.tar.xz" | sha256sum -c -; \
    mkdir -m 0755 /nix; tar -xf "${n}.tar.xz"; USER=root "${n}/install" --no-daemon --no-channel-add --no-modify-profile; rm -rf "${n}" "${n}.tar.xz"; \
    ln -s "$(readlink -f /root/.nix-profile/bin/nix)" /usr/local/bin/nix; nix --version
WORKDIR /work
