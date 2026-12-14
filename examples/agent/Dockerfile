FROM moonharbor-toolchain:local
LABEL io.moonharbor.protocol="autonomous-v1"
ENV HOME=/tmp
COPY agent.mbtx /agent.mbtx
ENTRYPOINT ["moon", "run", "--target-dir", "/tmp/agent-build", "/agent.mbtx"]
