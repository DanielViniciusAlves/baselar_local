FROM node:24-bookworm-slim AS build
WORKDIR /app
RUN corepack enable
ENV HUSKY=0 NUXT_TELEMETRY_DISABLED=1
COPY . .
RUN pnpm install --frozen-lockfile && pnpm build
FROM node:24-bookworm-slim
WORKDIR /app
COPY --from=build /app/.output .output
COPY --from=build /app/db db
COPY --from=build /app/node_modules/.pnpm/postgres@4.1.0/node_modules/postgres node_modules/postgres
USER node
CMD ["node", ".output/server/index.mjs"]
