# ---------------- Step 1 ----------------
# Runs on the builder's own architecture: the output is static files, identical for
# amd64 and arm64, so only the nginx stage below changes per platform (no emulation needed).
FROM --platform=$BUILDPLATFORM node:24-alpine AS build
WORKDIR /app
RUN corepack enable
COPY package.json pnpm-lock.yaml ./
RUN pnpm install --frozen-lockfile
COPY . .
RUN pnpm build

# ---------------- Step 2 ----------------
FROM nginxinc/nginx-unprivileged:1.30-alpine
ENV API_URL=http://ezstack-api:8080
COPY nginx/default.conf.template /etc/nginx/templates/default.conf.template
COPY --from=build /app/dist /usr/share/nginx/html
EXPOSE 8080
