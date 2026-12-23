# syntax=docker/dockerfile:1
FROM node:24-bookworm-slim@sha256:c86ecead9e55a5210ac1727de38a4ca840bf03dcaf34dc9749addbf383b1920c AS build
ARG MOONBIT_VERSION=1.0.0-rc1+3c0520448
ENV MOON_HOME=/opt/moon
ENV PATH=/opt/moon/bin:$PATH
RUN apt-get update \
    && apt-get install -y --no-install-recommends build-essential ca-certificates curl git libssl-dev openssl ffmpeg python3 \
    && rm -rf /var/lib/apt/lists/*
RUN curl --fail --silent --show-error --location --connect-timeout 30 --max-time 120 --retry 2 \
      https://cli.moonbitlang.com/install/unix.sh --output /tmp/install-moonbit.sh \
    && bash /tmp/install-moonbit.sh "$MOONBIT_VERSION" \
    && rm /tmp/install-moonbit.sh \
    && moon version --all
WORKDIR /workspace
COPY moon.work ./
COPY package.json package-lock.json ./
COPY backend/moon.mod backend/moon.mod
COPY frontend/moon.mod frontend/moon.mod
COPY editor/moon.mod editor/moon.mod
RUN moon update
RUN npm ci --ignore-scripts --no-audit --no-fund
COPY . .
RUN moon check \
    && moon fmt --check \
    && moon test --strip -j 2 \
    && moon test editor/core editor/collab editor/sync --target native --strip -j 2 \
    && node --test scripts/deploy-test.mjs scripts/deploy-pipeline-test.mjs scripts/offline-worker-test.mjs scripts/shell-assets-test.mjs \
    && moon build --release --strip -j 2 \
    && node --test scripts/attachment-api-test.mjs
ARG OURDOCS_REVISION
RUN test -n "$OURDOCS_REVISION" \
    && mkdir -p /out/public \
    && install -m 755 _build/native/release/build/ourdocs/backend/server/server.exe /out/server.exe \
    && install -m 755 deploy/office-convert /out/office-convert \
    && install -m 755 _build/native/release/build/ourdocs/backend/cli/cli.exe /out/ourdocs \
    && install -m 755 _build/native/release/build/ourdocs/backend/seed/seed.exe /out/seed.exe \
    && install -m 755 _build/native/release/build/ourdocs/backend/comment_migration/comment_migration.exe /out/comment_migration.exe \
    && cp frontend/public/index.html frontend/public/styles.css frontend/public/favicon.svg frontend/public/offline-worker.js /out/public/ \
    && node scripts/editor-css.mjs /out/public \
    && cp _build/js/release/build/ourdocs/frontend/main/main.js /out/public/app.js \
    && node scripts/syntax-assets.mjs /out/public \
    && node scripts/shell-assets.mjs /out/public \
    && touch /out/DB_MIGRATIONS \
    && printf '%s\n' "$OURDOCS_REVISION" > /out/REVISION \
    && printf '{"revision":"%s"}\n' "$OURDOCS_REVISION" > /out/public/version.json
FROM scratch AS release
COPY --from=build /out/ /
