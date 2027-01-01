# What buildLinux.sh builds in. An older Debian, because an app only starts on systems at least as new as this.
FROM docker.io/library/debian:12-slim
ENV RUSTUP_HOME=/opt/rustup CARGO_HOME=/opt/cargo PATH=/opt/cargo/bin:$PATH
RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential ca-certificates curl dpkg-dev file libssl-dev pkg-config \
    && rm -rf /var/lib/apt/lists/*
RUN curl --proto '=https' --tlsv1.2 -fsSL https://sh.rustup.rs | sh -s -- -y --profile minimal
RUN cargo install cargo-deb --version 3.7.0 --locked
