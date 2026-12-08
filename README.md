# SentimentAI: a DevSecOps delivery pipeline

[![CI](https://github.com/SaTliX/sentiment-ai/actions/workflows/ci.yml/badge.svg)](https://github.com/SaTliX/sentiment-ai/actions/workflows/ci.yml)

A FastAPI sentiment-prediction service used as the payload for a complete
delivery chain: Jenkins CI/CD, SonarQube quality gate, Trivy image scan,
publication to GitHub Container Registry, Terraform-managed staging, and
Prometheus/Grafana monitoring. Built for the DevOps module of my master's
degree.

> **The point of this project is the pipeline, not the model.** The
> "model" is a deliberately simple keyword scorer (`src/model.py`). It gives
> the pipeline something real to build, test, scan, deploy and monitor.

## Pipeline

```mermaid
flowchart LR
    A[Checkout] --> B[Lint<br/>flake8]
    B --> C[IaC validate<br/>terraform fmt / validate]
    C --> D[Build & test<br/>pytest, coverage &ge; 90%, pip-audit]
    D --> E[SonarQube analysis]
    E --> F{Quality gate}
    F --> G[Trivy image gate<br/>HIGH, CRITICAL, secrets]
    G --> H[Push to GHCR<br/>commit SHA + latest]
    H --> I[Terraform apply<br/>staging container]
    I --> J[Deploy check<br/>/health]
    J --> K[Smoke test<br/>API, metrics, Prometheus scrape, rules, Grafana]
```

| Stage | Tooling | Blocking |
|-------|---------|----------|
| Lint | flake8 on the code and the tests | yes |
| IaC validate | `terraform fmt -check`, `terraform validate` | yes |
| Build & test | Tests run in the image's `test` stage. The build fails under 90% coverage and on any known vulnerability in the runtime dependencies (`pip-audit`). The `runtime` stage is then built and tagged with the commit SHA. | yes |
| Static analysis | SonarQube scanner, coverage report imported | yes, through the Quality Gate (`abortPipeline: true`) |
| Image gate | Trivy: fixable HIGH or CRITICAL vulnerabilities, and secrets baked into the image | **yes**, nothing is pushed if it fails |
| Publish | `ghcr.io/satlix/sentiment-ai:<sha>` and `:latest` | yes |
| Deploy | Terraform (Docker provider): network, staging container with health check, Prometheus with its configuration and alert rules, Grafana with its data source | yes |
| Verify | `/health`, a real prediction, the custom metric on `/metrics`, **Prometheus actually scraping the API**, alert rules loaded, Grafana health | yes |

The SonarQube token, the registry token and the Grafana admin password live
in the Jenkins credential store. Each is injected only into the stage that
needs it and never written to the repository. Tool images (sonar-scanner,
Trivy, curl, Prometheus, Grafana) are pinned to exact versions.

Jenkins runs on a private host, so [GitHub Actions](.github/workflows/ci.yml)
repeats the checks publicly:
- lint, tests and `pip-audit`;
- a build of both image stages and the blocking Trivy scan;
- non-root, read-only runtime checks;
- `promtool`, then a live Prometheus that must scrape the API and load the rules;
- `terraform fmt` and `terraform validate`;
- gitleaks.

## Architecture

```mermaid
flowchart TB
    subgraph host["Docker host: cicd-network"]
        J[Jenkins] -->|terraform apply| S[sentiment-staging<br/>127.0.0.1:8001 → 8000]
        J --> SQ[SonarQube]
        P[Prometheus :9090] -->|scrape /metrics| S
        G[Grafana :3000] --> P
    end
    J -->|docker push| R[(GHCR)]
```

## The API

| Endpoint | Description |
|----------|-------------|
| `GET /health` | Liveness probe used by Docker, Terraform and the smoke test. |
| `POST /predict` | `{"text": "..."}` (1 to 5,000 characters) → `{"label": "POSITIVE" \| "NEGATIVE" \| "NEUTRAL", "score": number ≥ 0.5, "text": "..."}` (see gap 7) |
| `GET /metrics` | Prometheus metrics: HTTP metrics from the instrumentator, plus `sentiment_predictions_total{label,status}`, `sentiment_confidence_score{label}` and `sentiment_prediction_duration_seconds`. |

`monitoring/` holds the Prometheus scrape configuration, the Grafana data
source and four alert rules:
- p99 latency above 500 ms;
- 5xx rate above 5%;
- average confidence below 0.85, which serves as a drift signal;
- API not scraped.

## Run it

```bash
make test                                  # build the test stage and run the tests in it
make run                                   # runtime image, API on http://127.0.0.1:8001
curl -s -X POST 127.0.0.1:8001/predict -H 'Content-Type: application/json' \
     -d '{"text": "Ce produit est excellent !"}'

# Monitoring stack (needs the cicd-network network and a password)
docker network create cicd-network
GRAFANA_ADMIN_PASSWORD=... docker compose -f monitoring/docker-compose.yml up -d
```

Tests, without Docker:

```bash
pip install -r requirements-dev.txt
pytest tests/ --cov=src            # 15 tests, 100% coverage
```

The published image can also be pulled:
`docker pull ghcr.io/satlix/sentiment-ai:latest`.

## Security review

After the course I reviewed my own pipeline. These are the gaps I found and
what changed.

| # | Gap found | Why it mattered | Fix |
|---|-----------|-----------------|-----|
| 1 | Trivy ran with `--exit-code 0`. | The scan could never stop a deployment: it was a report, not a gate. | Blocking on fixable HIGH or CRITICAL vulnerabilities and on secrets, before the push. |
| 2 | Outdated pins: `pip-audit` found 17 known vulnerabilities in FastAPI 0.109.0, Starlette 0.35.1 and pytest 7.4.4. | This is exactly what gap 1 let through. | Pins upgraded (0 known vulnerabilities). `pip-audit` now runs in the pipeline. Test tools moved to `requirements-dev.txt`, outside the production image. |
| 3 | `monitoring/alerts.yml` and `monitoring/docker-compose.yml` still contained the PowerShell here-string that generated them, and Terraform started Prometheus without its configuration. | Alert rules were never loaded and the API was never scraped. The smoke test did not notice. | Files cleaned and validated with `promtool`. Terraform uploads the configuration, the rules and the Grafana data source into the containers. The smoke test checks that the target is up and that the rules are loaded. |
| 4 | Grafana admin password `admin`; every port published on all interfaces. | Default credentials on a monitoring UI. | Password comes from a Jenkins credential, passed to Terraform as a sensitive variable (a required variable in compose). Sign-up is disabled. Every port is bound to `127.0.0.1`. |
| 5 | The image ran as root, shipped the tests and `curl`, and several tool images used `:latest`. | Larger attack surface; builds were not reproducible. | Multi-stage build: a `test` stage, and a `runtime` stage with a non-root user (UID 10001), no tests and no curl, which runs read-only with all capabilities dropped. Every tool image is pinned. |
| 6 | Only 3 tests. | Coverage was high, but few behaviours were checked. | 15 tests: each label, input limits, metrics, the error path. 100% coverage; the gate is raised from 70% to 90%. |
| 7 | The keyword scorer matched substrings and did not cap its score: "bonjour" counted as *bon*, and five positive words gave 1.1. | The 0-1 score contract was broken and no test noticed. | Whole-word matching, score capped at 1.0, and the bound enforced by the response schema. |

## Project layout

```
src/          FastAPI app, request/response schemas, keyword model
tests/        API tests (pytest + TestClient)
infra/        Terraform: network, staging container, Prometheus, Grafana
monitoring/   Prometheus scrape config and alert rules
monitoring/grafana/  Grafana data source provisioning
Jenkinsfile   the 11-stage pipeline
Dockerfile    multi-stage: test stage and non-root runtime stage
.github/      public CI mirroring the Jenkins checks
```

## License

[MIT](LICENSE)
