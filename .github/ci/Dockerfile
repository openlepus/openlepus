# syntax=docker/dockerfile:1
# Pass the pinned base images and LLVM path via .github/ci/build-images.sh.
FROM ubuntu AS host
COPY tools/setup/versions.sh tools/setup/ubuntu-host.sh .github/ci/install-image-packages.sh /opt/

FROM host AS compile
RUN bash /opt/install-image-packages.sh image-base
ARG LLVM_BIN
ENV MOON_HOME=/opt/moon \
    PATH=/opt/moon/bin:$LLVM_BIN:$PATH

COPY tools/setup/install-moonbit.sh /tmp/moonbit/
RUN bash /tmp/moonbit/install-moonbit.sh "$MOON_HOME" \
    && rm -rf /tmp/moonbit

FROM host AS web-tools
RUN bash /opt/install-image-packages.sh image-web
COPY tests/e2e/package.json tests/e2e/package-lock.json /opt/web/
COPY tools/setup/install-web.sh /tmp/install-web.sh
RUN bash /tmp/install-web.sh /opt/web \
    && cp /opt/web/node_modules/@esbuild/*/bin/esbuild /opt/web/esbuild

FROM compile AS browser

# Chrome stable's upstream apt repository supports the amd64 runner.
RUN curl -fsSL --retry 3 https://dl.google.com/linux/linux_signing_key.pub \
       -o /usr/share/keyrings/google-chrome.asc \
    && printf '%s\n' \
       'deb [arch=amd64 signed-by=/usr/share/keyrings/google-chrome.asc] https://dl.google.com/linux/chrome/deb/ stable main' \
       > /etc/apt/sources.list.d/google-chrome.list \
    && bash /opt/install-image-packages.sh image-browser

COPY --from=web-tools /opt/web/node_modules /node_modules
ENV PATH=/node_modules/.bin:$PATH

FROM ubuntu AS arm64-sysroot
COPY tools/setup/versions.sh tools/setup/ubuntu-packages.sh /tmp/
RUN OPENLEPUS_APT_IN_CONTAINER=1 bash /tmp/ubuntu-packages.sh sysroot /opt/openlepus-sysroot
RUN OPENLEPUS_APT_IN_CONTAINER=1 bash /tmp/ubuntu-packages.sh efi /opt/openlepus-efi-headers

FROM alpine AS arm64-packages
RUN apk add --no-cache bash
COPY tools/setup/versions.sh tools/setup/alpine-packages.sh /tmp/
COPY platform/linux/device.packages platform/linux/lab.packages /tmp/
RUN mkdir -p /opt/openlepus-alpine/root /opt/openlepus-alpine/apk \
    && OPENLEPUS_APK_IN_CONTAINER=1 bash /tmp/alpine-packages.sh \
       /opt/openlepus-alpine/root /opt/openlepus-alpine/apk $(cat /tmp/device.packages /tmp/lab.packages)

# Device packaging and startup profiling require QEMU, but no browser.
FROM compile AS build
COPY --from=web-tools /opt/web/esbuild /usr/local/bin/esbuild
COPY --from=arm64-sysroot /opt/openlepus-sysroot /opt/openlepus-sysroot
COPY --from=arm64-sysroot /opt/openlepus-efi-headers /opt/openlepus-efi-headers
COPY --from=arm64-packages /opt/openlepus-alpine /opt/openlepus-alpine
ENV OPENLEPUS_ARM64_SYSROOT=/opt/openlepus-sysroot \
    OPENLEPUS_EFI_HEADERS=/opt/openlepus-efi-headers \
    OPENLEPUS_ALPINE_STORE=/opt/openlepus-alpine
RUN bash /opt/install-image-packages.sh image-build
