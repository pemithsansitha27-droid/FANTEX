# syntax=docker/dockerfile:1.7

# ── Dependencies ─────────────────────────────────────────────────────────────
FROM node:22-alpine AS deps
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci

# ── Build + prune to production dependencies ─────────────────────────────────
FROM deps AS build
WORKDIR /app
COPY tsconfig.json ./
COPY src ./src
RUN npm run build && npm prune --omit=dev

# ── Runtime ──────────────────────────────────────────────────────────────────
FROM node:22-alpine AS runtime
ENV NODE_ENV=production \
    HOST=0.0.0.0 \
    PORT=8080
WORKDIR /app
RUN addgroup -S fantex && adduser -S fantex -G fantex
COPY --from=build --chown=fantex:fantex /app/package.json ./package.json
COPY --from=build --chown=fantex:fantex /app/node_modules ./node_modules
COPY --from=build --chown=fantex:fantex /app/dist ./dist
USER fantex
EXPOSE 8080
HEALTHCHECK --interval=15s --timeout=3s --start-period=10s --retries=3 \
  CMD wget -qO- http://127.0.0.1:8080/health >/dev/null 2>&1 || exit 1
CMD ["node", "dist/server.js"]
