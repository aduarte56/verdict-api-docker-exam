# syntax=docker/dockerfile:1

# ---- BUILD ----
# Install the dependencies on an isolated layer. 
# contains UV and dependencies
FROM python:3.12-slim AS build

RUN apt-get update \
    && apt-get install -y --no-install-recommends --only-upgrade \
    openssl \
    libssl3t64 \
    passwd \
    login.defs \
    libzstd1 \
    && rm -rf /var/lib/apt/lists/*
# Gets UV version 0.9.2
COPY --from=ghcr.io/astral-sh/uv:0.9.2 /uv /bin/uv

# Adapting rules to the container.
ENV UV_COMPILE_BYTECODE=1 \
    UV_LINK_MODE=copy \
    UV_PYTHON_DOWNLOADS=never

WORKDIR /app

# Dependencies
COPY pyproject.toml uv.lock ./
RUN --mount=type=cache,target=/root/.cache/uv \
    uv sync --frozen --no-install-project --no-dev

# Code and corps
COPY app/ ./app/
COPY data/ ./data/
RUN --mount=type=cache,target=/root/.cache/uv \
    uv sync --frozen --no-dev

# ---- FINAL IMAGE ----
# Minimal base.
FROM python:3.12-slim AS final

# getting CURL for HEALTHCHECK.
RUN apt-get update \
    && apt-get upgrade -y \
    && apt-get install -y --no-install-recommends curl \
    && rm -rf /var/lib/apt/lists/*

# Setting an unpriviledged user
#RUN useradd --create-home --uid 1000 appuser
RUN useradd --create-home --uid 1000 appuser \
    && mkdir -p /home/appuser/.cache/huggingface \
    && chown -R appuser:appuser /home/appuser/.cache/huggingface

WORKDIR /app

#Copy the environment and the code
COPY --from=build --chown=appuser:appuser /app /app

# Virtual environment on the PATH, the model cache goes to the user (not root) folder
ENV PATH="/app/.venv/bin:$PATH" \
    HF_HOME=/home/appuser/.cache/huggingface

USER appuser

EXPOSE 8000

#Setting the healthcheck
HEALTHCHECK --interval=30s --timeout=3s --start-period=40s --retries=3 \
    CMD curl -f http://localhost:8000/health || exit 1

ENTRYPOINT ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]