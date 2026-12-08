# syntax=docker/dockerfile:1

# ---- test: dev dependencies and tests, used by the pipeline only ----
FROM python:3.12-slim AS test
WORKDIR /app
COPY requirements.txt requirements-dev.txt ./
RUN pip install --no-cache-dir -r requirements-dev.txt
COPY .coveragerc ./
COPY src/ ./src/
COPY tests/ ./tests/
CMD ["pytest", "tests/", "-v", "--cov=src", "--cov-fail-under=90"]

# ---- runtime: application only, non-root, no compiler, no curl ----
FROM python:3.12-slim AS runtime
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
WORKDIR /app
COPY requirements.txt ./
# Security updates for the base image packages, so fixed CVEs do not wait for a new python tag.
RUN apt-get update && apt-get upgrade -y --no-install-recommends \
 && rm -rf /var/lib/apt/lists/* \
 && pip install --no-cache-dir -r requirements.txt \
 && useradd --system --uid 10001 --no-create-home app
COPY src/ ./src/
USER 10001
EXPOSE 8000
HEALTHCHECK --interval=30s --timeout=5s --retries=3 \
  CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/health', timeout=3)"]
CMD ["uvicorn", "src.main:app", "--host", "0.0.0.0", "--port", "8000"]
