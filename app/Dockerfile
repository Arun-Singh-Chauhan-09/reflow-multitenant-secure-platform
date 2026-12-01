# Pin the base image by digest before you rely on it:
#   docker pull python:3.13-slim
#   docker inspect --format '{{index .RepoDigests 0}}' python:3.13-slim
# then use FROM python:3.13-slim@sha256:<digest>. Dependabot keeps the digest current.
FROM python:3.15-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1

WORKDIR /app

COPY requirements.txt .
# pip's installer is not needed at runtime; removing it shrinks the attack surface.
RUN pip install -r requirements.txt \
    && rm -rf /usr/local/lib/python3.*/ensurepip

# Owned by root and read-only (0555): the app user can run the code but never change it.
COPY --chmod=0555 app.py ./app.py

# Fixed numeric UID so Kubernetes runAsNonRoot can verify it.
USER 10001:10001
EXPOSE 8080

CMD ["python", "app.py"]
