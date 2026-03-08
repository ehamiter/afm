FROM mcr.microsoft.com/devcontainers/base:ubuntu-24.04

# Install Swift dependencies and swiftly as root
RUN apt-get update && apt-get install -y \
    binutils \
    git \
    curl \
    gnupg2 \
    libc6-dev \
    libcurl4-openssl-dev \
    libedit2 \
    libgcc-13-dev \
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

# Switch to vscode user for swiftly + Swift install
USER vscode

# Install swiftly and use it to install the latest Swift toolchain
RUN curl -L https://swift-server.github.io/swiftly/swiftly-install.sh | bash -s -- -y

# Add swiftly and Swift to PATH
ENV PATH="/home/vscode/.local/bin:/home/vscode/.local/share/swiftly/toolchains/latest/usr/bin:${PATH}"

# Install Claude Code
RUN curl -fsSL https://claude.ai/install.sh | bash
