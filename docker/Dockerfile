# docker/Dockerfile — the wheel build environment, as CI has it
# (.github/actions/setup-wasi-toolchain on ubuntu-24.04), for building on
# any machine with Docker: `make docker-build` (see ../Makefile).
#
# Only tools live in the image. The repo is mounted at /src, and the
# build caches (~/.cache, ~/cargo-target, cargo's registry) are named
# volumes, so a rebuild picks up where the last one stopped.

FROM ubuntu:24.04

ARG DEBIAN_FRONTEND=noninteractive

# Host toolchain: CPython builds a native interpreter before the wasm one
# (hence the -dev libraries), cryptography's build runs bindgen (which
# needs libclang), and the wheel builds use patch, unzip, git and python3.
RUN apt-get update && apt-get install -y --no-install-recommends \
      build-essential pkg-config autoconf automake libtool m4 \
      clang libclang-dev \
      ca-certificates curl git patch unzip zip xz-utils \
      python3 \
      zlib1g-dev libssl-dev libffi-dev libbz2-dev liblzma-dev \
      libsqlite3-dev libreadline-dev libncurses-dev uuid-dev \
    && rm -rf /var/lib/apt/lists/*

# wasi-sdk: the version the engine is built with (particle's Makefile).
ARG WASI_SDK_VERSION=35
RUN set -eu; \
    case "$(uname -m)" in \
      x86_64)  arch=x86_64; sha256=92848e3c1e3ba924d88489232ab916af7e7ff143ae9dd5f0e437ee0ba4e88d72 ;; \
      aarch64) arch=arm64;  sha256=9f80f1cf1a9fcbcd205a9ac1f0a73b3e979b1f21a91838969429a4fd6401c76d ;; \
      *) echo "unsupported arch $(uname -m)" >&2; exit 1 ;; \
    esac; \
    curl -fsSL -o /tmp/wasi-sdk.tar.gz \
      "https://github.com/WebAssembly/wasi-sdk/releases/download/wasi-sdk-${WASI_SDK_VERSION}/wasi-sdk-${WASI_SDK_VERSION}.0-${arch}-linux.tar.gz"; \
    echo "${sha256}  /tmp/wasi-sdk.tar.gz" | sha256sum -c -; \
    tar -xzf /tmp/wasi-sdk.tar.gz -C /opt; \
    mv "/opt/wasi-sdk-${WASI_SDK_VERSION}.0-${arch}-linux" /opt/wasi-sdk; \
    rm /tmp/wasi-sdk.tar.gz
ENV WASI_SDK_PATH=/opt/wasi-sdk

# Go, for the zip-wheel.go helpers.
ARG GO_VERSION=1.27.5
RUN set -eu; \
    case "$(uname -m)" in \
      x86_64)  arch=amd64; sha256=174b28eaedab04ef98bf14ee72d24122d14f66fcde618c76028b61d9f88fff91 ;; \
      aarch64) arch=arm64; sha256=6646f0fca41f88090aef3ebbfc2b93a80b33c329f16f8a140302809eea0ebbdb ;; \
    esac; \
    curl -fsSL -o /tmp/go.tar.gz "https://go.dev/dl/go${GO_VERSION}.linux-${arch}.tar.gz"; \
    echo "${sha256}  /tmp/go.tar.gz" | sha256sum -c -; \
    tar -xzf /tmp/go.tar.gz -C /usr/local; \
    rm /tmp/go.tar.gz
ENV PATH=/usr/local/go/bin:$PATH \
    GOCACHE=/root/.cache/go-build \
    GOMODCACHE=/root/.cache/go-mod

# uv, which makes the build tools' venvs.
ARG UV_VERSION=0.13.14
RUN set -eu; \
    case "$(uname -m)" in \
      x86_64)  arch=x86_64;  sha256=7102a7a85acbd33cd847451ead0b1e955ce28029e17ddb6bcc2bbc35f8fa2595 ;; \
      aarch64) arch=aarch64; sha256=491d65a789c851fd4c05d7bcd053086bcfd0c949f4bacf80dff267da2d2b16bc ;; \
    esac; \
    curl -fsSL -o /tmp/uv.tar.gz \
      "https://github.com/astral-sh/uv/releases/download/${UV_VERSION}/uv-${arch}-unknown-linux-gnu.tar.gz"; \
    echo "${sha256}  /tmp/uv.tar.gz" | sha256sum -c -; \
    tar -xzf /tmp/uv.tar.gz -C /usr/local/bin --strip-components=1; \
    rm /tmp/uv.tar.gz

# Rust with wasm32-wasip2, outside $HOME so the cache volumes don't hide
# it. Stable, as CI uses; the registry is a volume (see the Makefile).
ENV RUSTUP_HOME=/usr/local/rustup \
    CARGO_HOME=/usr/local/cargo \
    PATH=/usr/local/cargo/bin:$PATH
RUN curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs \
      | sh -s -- -y --no-modify-path --profile minimal --default-toolchain stable \
    && rustup target add wasm32-wasip2

# The repo is mounted from the host, owned by someone else.
RUN git config --global --add safe.directory '*'

WORKDIR /src
