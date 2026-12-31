FROM node:22.24.0-alpine3.25

ENV CHROME_BIN="/usr/bin/chromium-browser" \
    PUPPETEER_EXECUTABLE_PATH="/usr/bin/chromium-browser" \
    PUPPETEER_SKIP_DOWNLOAD="true"
RUN apk upgrade --no-cache \
    && apk add --no-cache \
    udev \
    ttf-freefont \
    chromium \
    && mkdir -p /crypto-data /crypto-data-api \
    && chown node:node /crypto-data /crypto-data-api

USER node
