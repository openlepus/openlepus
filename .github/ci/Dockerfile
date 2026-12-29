# syntax=docker/dockerfile:1
FROM ubuntu:26.04 AS compile

ARG DEBIAN_FRONTEND=noninteractive
RUN apt-get update -qq \
    && apt-get install -y --no-install-recommends \
       bash build-essential ca-certificates clang-21 cpio curl git jq \
       lld-21 llvm-21 make openssl pkg-config python3 xz-utils \
    && rm -rf /var/lib/apt/lists/*

ENV MOON_HOME=/opt/moon \
    PATH=/opt/moon/bin:/usr/lib/llvm-21/bin:$PATH

COPY tools/install-moonbit.sh /tmp/moonbit/
RUN bash /tmp/moonbit/install-moonbit.sh "$MOON_HOME" \
    && rm -rf /tmp/moonbit

FROM ubuntu:26.04 AS web-tools
RUN apt-get update -qq \
    && apt-get install -y --no-install-recommends ca-certificates nodejs npm
COPY tests/e2e/package.json tests/e2e/package-lock.json /opt/web/
RUN npm ci --prefix /opt/web --ignore-scripts --no-audit --no-fund \
    && cp /opt/web/node_modules/@esbuild/*/bin/esbuild /opt/web/esbuild

FROM compile AS browser

# Chrome stable's upstream apt repository supports the amd64 runner.
RUN curl -fsSL --retry 3 https://dl.google.com/linux/linux_signing_key.pub \
       -o /usr/share/keyrings/google-chrome.asc \
    && printf '%s\n' \
       'deb [arch=amd64 signed-by=/usr/share/keyrings/google-chrome.asc] https://dl.google.com/linux/chrome/deb/ stable main' \
       > /etc/apt/sources.list.d/google-chrome.list \
    && apt-get update -qq \
    && apt-get install -y --no-install-recommends google-chrome-stable nodejs \
       device-tree-compiler e2fsprogs fdisk gdisk libarchive-tools mtools qemu-efi-aarch64 \
       qemu-system-arm squashfs-tools tcpdump u-boot-tools unzip \
    && rm -rf /var/lib/apt/lists/*

COPY --from=web-tools /opt/web/node_modules /node_modules
ENV PATH=/node_modules/.bin:$PATH

FROM ubuntu:26.04 AS arm64-sysroot
COPY tools/ubuntu-packages.sh /tmp/ubuntu-packages.sh
RUN OPENLEPUS_APT_IN_CONTAINER=1 bash /tmp/ubuntu-packages.sh sysroot /opt/openlepus-sysroot
RUN OPENLEPUS_APT_IN_CONTAINER=1 bash /tmp/ubuntu-packages.sh efi /opt/openlepus-efi-headers

FROM alpine:3.23 AS arm64-packages
RUN apk add --no-cache bash
COPY tools/alpine-packages.sh /tmp/alpine-packages.sh
COPY platform/linux/lab.packages /tmp/lab.packages
RUN mkdir -p /opt/openlepus-alpine/root /opt/openlepus-alpine/apk \
    && OPENLEPUS_APK_IN_CONTAINER=1 bash /tmp/alpine-packages.sh \
       /opt/openlepus-alpine/root /opt/openlepus-alpine/apk $(cat /tmp/lab.packages)

# Device packaging and startup profiling require QEMU, but no browser.
FROM compile AS build
COPY --from=web-tools /opt/web/esbuild /usr/local/bin/esbuild
COPY --from=arm64-sysroot /opt/openlepus-sysroot /opt/openlepus-sysroot
COPY --from=arm64-sysroot /opt/openlepus-efi-headers /opt/openlepus-efi-headers
COPY --from=arm64-packages /opt/openlepus-alpine /opt/openlepus-alpine
ENV OPENLEPUS_ARM64_SYSROOT=/opt/openlepus-sysroot \
    OPENLEPUS_EFI_HEADERS=/opt/openlepus-efi-headers \
    OPENLEPUS_ALPINE_STORE=/opt/openlepus-alpine
RUN apt-get update -qq \
    && apt-get install -y --no-install-recommends \
       bc bison device-tree-compiler e2fsprogs fdisk flex gdisk libarchive-tools \
       libatomic1 libelf-dev libfdt1 libglib2.0-0t64 libslirp0 libssl-dev mtools qemu-efi-aarch64 qemu-system-arm tcpdump \
       squashfs-tools u-boot-tools unzip \
    && rm -rf /var/lib/apt/lists/*
