# EgvoX Web PWA (Next.js standalone). Server configuration (Supabase public key, API origin, allowed origins) is read
# at runtime; only the public canonical site URL is used at build time for metadata.
FROM oven/bun:1.4.4 AS deps
WORKDIR /app
COPY package.json bun.lock ./
RUN bun install --frozen-lockfile

FROM node:22-slim AS build
WORKDIR /app
ARG NEXT_PUBLIC_SITE_URL=https://egvox.com
ENV NEXT_PUBLIC_SITE_URL=$NEXT_PUBLIC_SITE_URL NEXT_TELEMETRY_DISABLED=1
COPY --from=deps /app/node_modules ./node_modules
COPY . .
RUN npx next build

FROM node:22-slim AS run
WORKDIR /app
ENV NODE_ENV=production NEXT_TELEMETRY_DISABLED=1 HOSTNAME=0.0.0.0
RUN useradd --system --uid 10001 egvox
COPY --from=build --chown=egvox /app/.next/standalone ./
COPY --from=build --chown=egvox /app/.next/static ./.next/static
COPY --from=build --chown=egvox /app/public ./public
USER egvox
EXPOSE 3000
CMD ["node", "server.js"]
