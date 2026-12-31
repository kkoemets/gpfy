# Production image. Build context: repository root.
FROM node:22.24.0-alpine3.25 AS build

ENV PUPPETEER_SKIP_DOWNLOAD="true"

WORKDIR /crypto-data
COPY crypto-data/package.json crypto-data/package-lock.json ./
RUN npm ci --ignore-scripts
COPY crypto-data/tsconfig.json crypto-data/tsconfig.release.json ./
COPY crypto-data/src ./src
RUN npm run build

WORKDIR /crypto-data-api
COPY crypto-data-api/package.json crypto-data-api/package-lock.json ./
RUN npm ci --ignore-scripts
COPY crypto-data-api/nest-cli.json crypto-data-api/tsconfig.json crypto-data-api/tsconfig.build.json ./
COPY crypto-data-api/src ./src
RUN npm run build \
    && npm prune --omit=dev --ignore-scripts \
    && cd /crypto-data \
    && npm prune --omit=dev --ignore-scripts

FROM node:22.24.0-alpine3.25

ENV NODE_ENV="production" \
    CHROME_BIN="/usr/bin/chromium-browser" \
    PUPPETEER_EXECUTABLE_PATH="/usr/bin/chromium-browser"
RUN apk upgrade --no-cache \
    && apk add --no-cache \
    udev \
    ttf-freefont \
    chromium

COPY --from=build /crypto-data/package.json /crypto-data/
COPY --from=build /crypto-data/node_modules /crypto-data/node_modules
# The library caches its daily chart screenshots next to its compiled code.
COPY --from=build --chown=node:node /crypto-data/lib /crypto-data/lib
COPY --from=build /crypto-data-api/package.json /crypto-data-api/
COPY --from=build /crypto-data-api/node_modules /crypto-data-api/node_modules
COPY --from=build /crypto-data-api/dist /crypto-data-api/dist

WORKDIR /crypto-data-api
USER node
CMD ["node", "dist/main.js"]
