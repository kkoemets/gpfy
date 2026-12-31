FROM python:3.13.18-alpine3.25

ENV PYTHONUNBUFFERED="1" \
    PYTHONDONTWRITEBYTECODE="1"
RUN apk upgrade --no-cache \
    && adduser -D -u 10001 bot

USER bot
