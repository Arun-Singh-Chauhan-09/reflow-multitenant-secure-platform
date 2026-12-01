# Pin the base image by digest before you rely on it:
#   docker pull python:3.15-slim
#   docker inspect --format '{{index .RepoDigests 0}}' python:3.15-slim
# then use FROM python:3.15-slim@sha256:<digest>. Dependabot keeps the digest current.

# --- Stage 1: install dependencies (pip lives only here) ---------------------
FROM python:3.15-slim AS build
WORKDIR /build
COPY requirements.txt .
RUN pip install --no-cache-dir --prefix=/install -r requirements.txt

# --- Stage 2: runtime ----------------------------------------------------------
FROM python:3.15-slim

LABEL org.opencontainers.image.source="https://github.com/Arun-Singh-Chauhan-09/reflow-multitenant-secure-platform" \
      org.opencontainers.image.description="Tenant events API (portfolio project, not affiliated with Reflow)"

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

# Patch OS packages, then remove pip and its bundled libraries: the app never
# installs anything at runtime, and the image scan found HIGH CVEs in pip's
# vendored packages. Less software = fewer CVEs to chase.
RUN apt-get update \
    && apt-get -y --no-install-recommends upgrade \
    && rm -rf /var/lib/apt/lists/* \
    && python -m pip uninstall -y pip \
    && rm -rf /usr/local/lib/python3.*/ensurepip

COPY --from=build /install /usr/local

WORKDIR /app
# Owned by root and read-only (0555): the app user can run the code but never change it.
COPY --chmod=0555 app.py ./app.py

# Fixed numeric UID so Kubernetes runAsNonRoot can verify it.
USER 10001:10001
EXPOSE 8080

CMD ["python", "app.py"]
