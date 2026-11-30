# EgvoX FastAPI service (API + in-process durable workers). No secrets are baked into the image: all configuration is
# provided at runtime by the deployment platform.
FROM python:3.12-slim AS base
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 PIP_NO_CACHE_DIR=1 PIP_DISABLE_PIP_VERSION_CHECK=1
# ffmpeg/ffprobe: technical validation of private media (Phase 09) and portfolio previews (Phase 04).
RUN apt-get update && apt-get install -y --no-install-recommends ffmpeg ca-certificates && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY pyproject.toml README.md ./
COPY app ./app
COPY domains ./domains
COPY shared ./shared
COPY workers ./workers
RUN pip install . && useradd --system --uid 10001 --home /app egvox && mkdir -p /tmp/egvox && chown egvox /tmp/egvox
USER egvox
ENV TMPDIR=/tmp/egvox
EXPOSE 8000
CMD ["sh", "-c", "exec uvicorn app.main:app --host :: --port ${PORT:-8000} --proxy-headers --forwarded-allow-ips='*' --no-server-header"]
