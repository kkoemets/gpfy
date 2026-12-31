# Production image. Build context: repository root.
FROM python:3.13.18-alpine3.25

ENV PYTHONUNBUFFERED="1" \
    PYTHONDONTWRITEBYTECODE="1"
RUN apk upgrade --no-cache \
    && adduser -D -u 10001 bot

WORKDIR /telegram-client
COPY client/requirements.txt ./
RUN pip install --no-cache-dir -r requirements.txt
COPY client/src ./

USER bot
CMD ["python", "run_telegram_bot.py"]
