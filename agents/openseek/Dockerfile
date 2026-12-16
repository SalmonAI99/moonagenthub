FROM moonharbor-swe-agi:local AS fetch
LABEL io.moonharbor.protocol="autonomous-v1"
# Require the pinned prebuilt CLI at build time, not during a trial.
RUN moonx moonbitlang/openseek@0.9.2 --version \
    && install -m 0644 "$MOON_HOME/registry/cache/assets/moonbitlang/openseek/0.9.2/openseek.wasm" /opt/openseek.wasm
# Keep only the CLI and toolchain, never the package registry or download cache.
FROM moonharbor-swe-agi:local
LABEL io.moonharbor.protocol="autonomous-v1"
RUN rm -rf /opt/moon/registry /opt/moon/cache
COPY --from=fetch /opt/openseek.wasm /opt/openseek.wasm
COPY agent.mbtx /opt/agent.mbtx
ENTRYPOINT ["moon", "run", "--target-dir", "/tmp/openseek-build", "/opt/agent.mbtx"]
