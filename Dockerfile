# syntax=docker/dockerfile:1

# ==========================================
# Stage 1: Builder (Chainguard Wolfi Dev)
# ==========================================
FROM cgr.dev/chainguard/python@sha256:3930eb9314f1eeeeafccf2e0f1c00e18e8468f49ae2a5a597e614e85d3b8d0e4 AS builder

# Root required in builder to create /opt/venv and /app
USER 0:0
WORKDIR /app

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PIP_NO_CACHE_DIR=1

# Create isolated virtual environment
RUN python -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"

# Install runtime dependencies (+ tzdata for distroless zoneinfo) and strip packaging tools
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt tzdata && \
    pip uninstall -y pip setuptools wheel 2>/dev/null || true && \
    rm -rf /opt/venv/bin/pip*

# Copy application source and pre-collect compressed WhiteNoise static assets
COPY core ./core
COPY myproject ./myproject
COPY manage.py .
RUN DJANGO_SETTINGS_MODULE=myproject.settings python manage.py collectstatic --noinput

# ==========================================
# Stage 2: Runtime (Chainguard Distroless)
# ==========================================
FROM cgr.dev/chainguard/python@sha256:79e8f773b2fee7ff2dce522df8de46877411cf588a6d3b8180d0f925fec90d0a AS runtime

WORKDIR /app

ENV PATH="/opt/venv/bin:$PATH" \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    DJANGO_SETTINGS_MODULE=myproject.settings

# Immutable runtime filesystem: owned by root:root, read/exec only for non-root UID 65532
COPY --from=builder --chown=root:root /opt/venv /opt/venv
COPY --from=builder --chown=root:root /app/core ./core
COPY --from=builder --chown=root:root /app/myproject ./myproject
COPY --from=builder --chown=root:root /app/manage.py ./
COPY --from=builder --chown=root:root /app/staticfiles ./staticfiles

# Enforce non-root execution (Chainguard nonroot UID/GID)
USER 65532:65532

EXPOSE 8000

# Distroless exec-form healthcheck using Python stdlib (no shell/curl required)
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
    CMD ["/opt/venv/bin/python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/admin/login/', timeout=3)"]

# Exec-form ENTRYPOINT ensures Gunicorn receives SIGTERM/SIGINT as PID 1
ENTRYPOINT ["/opt/venv/bin/gunicorn"]
CMD ["myproject.wsgi:application", "--bind", "0.0.0.0:8000", "--workers", "2", "--threads", "4", "--worker-tmp-dir", "/dev/shm", "--access-logfile", "-", "--error-logfile", "-"]
