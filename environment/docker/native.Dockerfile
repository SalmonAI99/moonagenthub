# Only the standalone agent module enters the build context.
FROM ubuntu:24.04 AS toolchain
ENV MOON_HOME=/opt/moon
ENV PATH=/opt/moon/bin:$PATH
ARG MOONBIT_VERSION=latest
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    ca-certificates curl gcc libc6-dev make gzip tar && rm -rf /var/lib/apt/lists/*
RUN curl -fsSL https://cli.moonbitlang.com/install/unix.sh -o /tmp/install.sh \
    && bash /tmp/install.sh "$MOONBIT_VERSION" && moon version

# SWE-AGI custom test runners use Python; some modules target JavaScript.
FROM toolchain AS swe-agi
RUN apt-get update && apt-get install -y --no-install-recommends python3 nodejs git \
    && rm -rf /var/lib/apt/lists/* && moon update
ENV HOME=/tmp

FROM toolchain AS build
WORKDIR /src
COPY moon.mod ./
RUN apt-get update && apt-get install -y --no-install-recommends git && moon update
COPY agent/ ./
RUN moon build --target native --release . && cp _build/native/release/build/*.exe /agent

# Ship the toolchain, not the builder's dependency cache or agent sources.
FROM toolchain
ENV HOME=/tmp
LABEL io.moonharbor.protocol="autonomous-v1"
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    ca-certificates python3 python-is-python3 && rm -rf /var/lib/apt/lists/*
COPY --from=build /agent /usr/local/bin/agent
USER 65534:65534
ENTRYPOINT ["/usr/local/bin/agent"]
