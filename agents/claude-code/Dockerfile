# Install the pinned CLI at build time, not during a trial.
FROM node:22-bookworm-slim AS fetch
RUN npm install --global --prefix /opt/cli --no-fund --no-audit @anthropic-ai/claude-code@2.1.348 \
    && /opt/cli/bin/claude --version
# Keep the CLI, Node and the MoonBit toolchain, never the package registry or download cache.
FROM moonharbor-swe-agi:local
LABEL io.moonharbor.protocol="autonomous-v1"
# The CLI keeps its settings and sessions in a home of its own, outside /work.
RUN rm -rf /opt/moon/registry /opt/moon/cache && install -d -m 1777 /home/agent
ENV HOME=/home/agent
COPY --from=fetch /usr/local/bin/node /usr/local/bin/node
COPY --from=fetch /opt/cli /opt/cli
ENV PATH=/opt/cli/bin:$PATH
COPY agent.mbtx /opt/agent.mbtx
ENTRYPOINT ["moon", "run", "--target-dir", "/tmp/claude-code-build", "/opt/agent.mbtx"]
