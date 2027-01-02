# Modlight server. Build from the repository root (it needs spec/):
#   docker build -f server/Dockerfile -t modlight-server .
# wireproxy: WireGuard in user space, for ModLight Cloud's tunnel. Built from a pinned tag, for the
# platform being built (amd64 or arm64), without cgo so it runs on the slim image.
FROM --platform=$BUILDPLATFORM golang:1.26-bookworm AS wireproxy
ARG TARGETOS
ARG TARGETARCH
ARG WIREPROXY_VERSION=v1.1.3
RUN git clone --depth 1 --branch "$WIREPROXY_VERSION" https://github.com/windtf/wireproxy /src \
 && cd /src \
 && CGO_ENABLED=0 GOOS="${TARGETOS:-linux}" GOARCH="${TARGETARCH:-amd64}" \
    go build -trimpath -ldflags "-s -w" -o /out/wireproxy ./cmd/wireproxy

FROM node:24-bookworm-slim AS deps
WORKDIR /app/server
COPY server/package.json server/package-lock.json ./
# better-sqlite3 ships prebuilt binaries for linux x64/arm64; only production dependencies.
RUN npm ci --omit=dev

FROM node:24-bookworm-slim
WORKDIR /app
ENV NODE_ENV=production DATA_DIR=/data PORT=8080 SPEC_DIR=/app/spec
# tini forwards SIGTERM so `docker stop` closes the server instead of waiting for the kill.
RUN apt-get update \
 && apt-get install -y --no-install-recommends tini \
 && rm -rf /var/lib/apt/lists/*
COPY --from=wireproxy /out/wireproxy /usr/local/bin/wireproxy
COPY --from=deps /app/server/node_modules ./server/node_modules
COPY server/package.json ./server/
COPY server/src ./server/src
# The shared rules: GPU table, regions, the pod's start script and watchdog.
COPY spec/data ./spec/data
COPY spec/pod ./spec/pod
# `docker exec <container> modlight-code`: a new pairing code; `modlight-info`: the connection box
# (`modlight-info de` or `en` picks the language and keeps it);
# `modlight-cloud <CODE> | status | disconnect`: ModLight Cloud.
RUN printf '#!/bin/sh\nexec node --disable-warning=ExperimentalWarning /app/server/src/cli.ts new-code "$@"\n' > /usr/local/bin/modlight-code \
 && printf '#!/bin/sh\nexec node --disable-warning=ExperimentalWarning /app/server/src/cli.ts info "$@"\n' > /usr/local/bin/modlight-info \
 && printf '#!/bin/sh\nexec node --disable-warning=ExperimentalWarning /app/server/src/cli.ts cloud "$@"\n' > /usr/local/bin/modlight-cloud \
 && chmod 755 /usr/local/bin/modlight-code /usr/local/bin/modlight-info /usr/local/bin/modlight-cloud
RUN mkdir -p /data && chown -R node:node /data
USER node
VOLUME ["/data"]
# Inside the container it stays 8080; docker-compose.yml publishes it as 7636 on the machine.
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s \
  CMD node -e "fetch('http://127.0.0.1:'+(process.env.PORT||8080)+'/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"
ENTRYPOINT ["/usr/bin/tini", "--"]
CMD ["node", "--disable-warning=ExperimentalWarning", "server/src/index.ts"]
