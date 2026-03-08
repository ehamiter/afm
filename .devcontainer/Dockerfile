FROM mcr.microsoft.com/devcontainers/base:ubuntu-24.04

# Install Swift dependencies as root
RUN apt-get update && apt-get install -y \
    binutils \
    curl \
    gnupg2 \
    libc6-dev \
    libcurl4-openssl-dev \
    libedit2 \
    libgcc-13-dev \
    libncurses6 \
    libpython3-dev \
    libsqlite3-dev \
    libstdc++-13-dev \
    libxml2-dev \
    libz3-dev \
    pkg-config \
    tzdata \
    unzip \
    zlib1g-dev \
    && rm -rf /var/lib/apt/lists/*

# Install Swift as root into /opt/swift
ARG SWIFT_VERSION=6.0.3
RUN SWIFT_TARBALL="swift-${SWIFT_VERSION}-RELEASE-ubuntu24.04-aarch64.tar.gz" && \
    curl -fsSL "https://download.swift.org/swift-${SWIFT_VERSION}-release/ubuntu2404-aarch64/swift-${SWIFT_VERSION}-RELEASE/${SWIFT_TARBALL}" \
    -o /tmp/swift.tar.gz && \
    tar -xzf /tmp/swift.tar.gz -C /opt && \
    mv "/opt/swift-${SWIFT_VERSION}-RELEASE-ubuntu24.04-aarch64" /opt/swift && \
    rm /tmp/swift.tar.gz && \
    ln -s /opt/swift/usr/bin/swift /usr/local/bin/swift && \
    ln -s /opt/swift/usr/bin/swiftc /usr/local/bin/swiftc

USER vscode

# Install Claude Code
RUN curl -fsSL https://claude.ai/install.sh | bash
