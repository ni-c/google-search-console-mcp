# Build stage
#
# node:26-alpine is the ACTIVE LTS line, not the newest tag — roughly half of all
# Node majors never become LTS, so "newest" and "supported" are different things.
# Only the major belongs in this note. A patch version written here would be
# falsified by the next digest bump, which would arrive red for a reason nobody
# needs to act on. CI checks the claim instead, on every run
# (.github/scripts/check-base-image-pin.sh): `node:lts-alpine` and
# `node:26-alpine` must resolve to the same digest, and the digest pinned below
# must be a Node 26 image. The day 26 leaves LTS, that fails.
FROM node:26-alpine@sha256:0b8e30cad39525bc7475b098af04fae90f37a981945a51bc129288087ec9129f AS build
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --ignore-scripts
COPY tsconfig.json ./
COPY src ./src
RUN npm run build && npm prune --omit=dev --ignore-scripts

# Runtime
FROM node:26-alpine@sha256:0b8e30cad39525bc7475b098af04fae90f37a981945a51bc129288087ec9129f

# The pinned base ships openssl 3.5.9-r0, which has CVE-2026-124709 (HIGH).
# Named packages rather than `apk upgrade`, so the rest of the image stays
# what the digest says. The marker is read by
# .github/scripts/check-base-image-workarounds.sh, which fails CI once the
# base digest carries 3.5.9-r2 itself; marker and RUN line go in that change.
# base-image-workaround: CVE-2026-124709 libcrypto3>=3.5.9-r2 libssl3>=3.5.9-r2
RUN apk add --no-cache --upgrade libcrypto3 libssl3
WORKDIR /app
ENV NODE_ENV=production

COPY --from=build /app/node_modules ./node_modules
COPY --from=build /app/dist ./dist
# The server reports its version from package.json at runtime. The lockfile
# is not read by anything in this image — the dependency tree is already in
# node_modules — so it stays out.
COPY package.json ./

# The base image's bundled npm is a frequent source of HIGH findings and this
# image never installs anything — remove it rather than carrying its CVEs.
RUN rm -rf /usr/local/lib/node_modules/npm /usr/local/bin/npm /usr/local/bin/npx
# yarn (/opt/yarn-v*, two symlinks in /usr/local/bin) and corepack ship in the
# base image beside npm, and nothing here runs either: same reasoning, same
# layer. Checked after the build with `which yarn npm npx corepack`.
RUN rm -rf /opt/yarn-v* /usr/local/bin/yarn /usr/local/bin/yarnpkg \
    /usr/local/lib/node_modules/corepack /usr/local/bin/corepack

# Ownership proof for the MCP Registry: must match server.json's name exactly.
LABEL io.modelcontextprotocol.server.name="io.github.ni-c/google-search-console-mcp"

# Drop root: the node image ships an unprivileged `node` user (uid 1000).
USER node

# stdio transport only — no port, no healthcheck. The server starts without
# credentials (tools stay listable, so registries and inspectors can introspect
# it); every call then fails with setup instructions instead of reaching Google.
ENTRYPOINT ["node", "dist/index.js"]
