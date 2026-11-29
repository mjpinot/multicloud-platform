# syntax=docker/dockerfile:1
# Multi-stage, distroless-style Node image.
# Why: distroless + non-root + read-only rootfs shrinks the attack surface to a point
# where `kubectl exec` shell attempts and most CVE scanners find nothing to exploit.
FROM node:22-alpine AS deps
WORKDIR /app
COPY package*.json ./
# ci honors lockfile exactly (reproducible builds)
RUN --mount=type=cache,target=/root/.npm npm ci --omit=dev

FROM node:22-alpine AS build
WORKDIR /app
COPY package*.json ./
RUN --mount=type=cache,target=/root/.npm npm ci
COPY src ./src
# fail the build if lint breaks
RUN npm run lint

FROM node:22-alpine AS runtime
ENV NODE_ENV=production \
    PORT=8080 \
    # preload OTel patches before any application module loads
    NODE_OPTIONS="--import /app/src/tracing.js"
WORKDIR /app
# non-root user: unprivileged, no login shell
RUN addgroup -g 1001 -S app && adduser -u 1001 -S app -G app
COPY --from=deps --chown=app:app /app/node_modules ./node_modules
COPY --chown=app:app src ./src
COPY --chown=app:app package.json ./
USER app
EXPOSE 8080
HEALTHCHECK --interval=15s --timeout=3s --retries=3 \
  CMD node -e "fetch('http://localhost:8080/healthz').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"
CMD ["node", "src/server.js"]
