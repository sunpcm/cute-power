FROM node:24.15.0-bookworm-slim AS base
WORKDIR /app
ENV NEXT_TELEMETRY_DISABLED=1
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates openssl \
    && rm -rf /var/lib/apt/lists/*

FROM base AS dependencies
COPY package*.json ./
COPY prisma/schema.prisma prisma/
RUN npm ci --no-audit --no-fund && npm run db:generate

FROM dependencies AS tools
COPY --chown=node:node . .
USER node
CMD ["npm", "run", "db:migrate"]

FROM tools AS builder
USER root
RUN mkdir -p public && npm run build

FROM base AS runner
ENV NODE_ENV=production HOSTNAME=0.0.0.0 PORT=3216
COPY --from=builder --chown=node:node /app/.next/standalone ./
COPY --from=builder --chown=node:node /app/.next/static ./.next/static
COPY --from=builder --chown=node:node /app/public ./public
COPY --from=builder --chown=node:node /app/node_modules/.prisma/client ./node_modules/.prisma/client
USER node
EXPOSE 3216
CMD ["node", "server.js"]
