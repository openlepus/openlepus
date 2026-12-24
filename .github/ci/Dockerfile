# syntax=docker/dockerfile:1
FROM ubuntu:26.04 AS compile

ARG DEBIAN_FRONTEND=noninteractive
RUN apt-get update -qq \
    && apt-get install -y --no-install-recommends \
       bash build-essential ca-certificates clang-18 cpio curl git jq \
       lld-18 llvm-18 make openssl pkg-config python3 xz-utils \
    && rm -rf /var/lib/apt/lists/*

ENV MOON_HOME=/opt/moon \
    MOON_TOOLCHAIN_ROOT=/opt/openlepus-llvm \
    PATH=/opt/moon/bin:/usr/lib/llvm-18/bin:$PATH

COPY tools/install-moonbit.sh tools/prepare-llvm.sh /tmp/moonbit/
RUN bash /tmp/moonbit/install-moonbit.sh "$MOON_HOME" \
    && bash /tmp/moonbit/prepare-llvm.sh "$MOON_TOOLCHAIN_ROOT" \
    && rm -rf /tmp/moonbit

FROM node:22-bookworm-slim AS node-runtime

FROM compile AS browser
COPY --from=node-runtime /usr/local/bin/node /usr/local/bin/node
COPY --from=node-runtime /usr/local/lib/node_modules/npm /usr/local/lib/node_modules/npm
RUN ln -s ../lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm

# Chrome stable's upstream apt repository supports the amd64 runner.
RUN curl -fsSL --retry 3 https://dl.google.com/linux/linux_signing_key.pub \
       -o /usr/share/keyrings/google-chrome.asc \
    && printf '%s\n' \
       'deb [arch=amd64 signed-by=/usr/share/keyrings/google-chrome.asc] https://dl.google.com/linux/chrome/deb/ stable main' \
       > /etc/apt/sources.list.d/google-chrome.list \
    && apt-get update -qq \
    && apt-get install -y --no-install-recommends google-chrome-stable \
    && rm -rf /var/lib/apt/lists/*

FROM debian:13-slim AS arm64-sysroot
COPY tools/debian-packages.sh /tmp/debian-packages.sh
RUN OPENLEPUS_APT_IN_CONTAINER=1 bash /tmp/debian-packages.sh sysroot /opt/openlepus-sysroot
RUN OPENLEPUS_APT_IN_CONTAINER=1 bash /tmp/debian-packages.sh efi /opt/openlepus-efi-headers

FROM alpine:3.23 AS arm64-packages
RUN apk add --no-cache bash
COPY tools/alpine-packages.sh /tmp/alpine-packages.sh
COPY platform/linux/lab.packages /tmp/lab.packages
RUN mkdir -p /opt/openlepus-alpine/root /opt/openlepus-alpine/apk \
    && OPENLEPUS_APK_IN_CONTAINER=1 bash /tmp/alpine-packages.sh \
       /opt/openlepus-alpine/root /opt/openlepus-alpine/apk $(cat /tmp/lab.packages)

FROM browser AS system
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
       u-boot-tools unzip \
    && rm -rf /var/lib/apt/lists/*
