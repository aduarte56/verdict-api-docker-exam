---
title: "Arquitecture Decision Record -Verdict-api"
output: github_document
---

# Architecture Decision Record 

## 1. Base Image Selection

- **API Runtime & Build (`python:3.12-slim`):**
Chosen over full `python:3.12` images to keep the image footprint smaller and reduce installed packages while preserving glibc/binary compatibility for Python packages and native extensions.
Alpine (`python:3.12-alpine`) was avoided for a beginner setup to prevent `musl` wheel compilation issues and slower builds.
- **Dependency Installer (`ghcr.io/astral-sh/uv:0.9.2`):** 
Copied into the `build` stage to install dependencies quickly and reproducibly from `uv.lock` without keeping `uv` in the runtime image.
- **Runtime Healthcheck Utility (`curl`):** 
Installed with `--no-install-recommends` in the `final` stage (with `/var/lib/apt/lists/*` cleaned up) so `HEALTHCHECK` can probe `http://localhost:8000/health`.
- **Vector Database (`qdrant/qdrant:v1.18.2`):** 
Pinned to an explicit version tag rather than `latest` for predictable local and CI startup behavior.

## 2. Multi-Stage Caching Boundaries

- **Build vs. Runtime Separation:** 
The `build` stage installs dependencies and application code, while the `final` stage copies `/app` with `--chown=appuser:appuser` and runs under non-root `appuser` (`UID 1000`). Build tools and temporary build layers stay out of the final runtime image.
- **Dependency-First Layer Ordering:** 
`pyproject.toml` and `uv.lock` are copied and synced (`uv sync --frozen --no-install-project --no-dev`) before `app/` and `data/` are copied and synced (`uv sync --frozen --no-dev`). Changes to application code or data reuse the cached dependency layer instead of reinstalling packages.
- **Deterministic Sync & Build Cache:** 
Using `--frozen` enforces exact lockfile versions (`uv.lock`), `UV_PYTHON_DOWNLOADS=never` avoids unexpected interpreter downloads, and `--mount=type=cache,target=/root/.cache/uv` speeds up repeated builds while keeping cache artifacts out of image layers.
- **Build Context Filtering (`.dockerignore`):** 
Excludes unnecessary local files (such as `.git`, `.venv`, `__pycache__`, local secrets/env files, and test/doc files) so the Docker build context stays lean and avoids leaking local files into the image.

## 3. Storage Persistence Mapping and Rationales

| Resource / Path | Mechanism | Mount Target | Rationale |
| :--- | :--- | :--- | :--- |
| Vector database state | Named volume (`qdrant-storage`) | `/qdrant/storage` | Preserves Qdrant collections and indexed vectors across container restarts instead of losing data inside an ephemeral container layer. |
| Hugging Face cache | Named volume (`hf-cache`) + `HF_HOME` | `/home/appuser/.cache/huggingface` | Avoids re-downloading embedding models on every container start, paired with directory creation/ownership for `appuser` to prevent `Permission denied` errors. |
| Test reports | Named volume (`test-reports`) | `/reports` | Allows the `tests` container (`--profile test`, querying `http://api:8000` over the Compose network) to write JUnit XML reports to a mounted volume for retrieval. |
| Non-secret runtime config | `.env` + Compose `environment:` | `API_PORT`, `QDRANT_URL` | Externalizes ports and service URLs without hardcoding environment-specific values in `compose.yaml`. |

In CI, `docker compose --profile test down -v` cleans up the test stack and volumes after test execution so test runs start from a clean state.

## 4. Secret Management Design

- **Application Secrets via Docker Secrets:** Sensitive credentials/secrets for the stack are declared under top-level `secrets:` in `compose.yaml` and mounted into `api` via `secrets:` rather than passed as plain `environment:` variables, reducing accidental exposure in `docker inspect`, process listings, or plain environment dumps.
- **Registry Authentication via Ephemeral `GITHUB_TOKEN`:** In GitHub Actions, authentication to `ghcr.io` uses `${{ secrets.GITHUB_TOKEN }}` with explicit least-privilege `permissions:` (`contents: read`, `packages: write`) rather than storing a long-lived Personal Access Token (PAT) in repository secrets.

## 5. Vulnerability Scan Findings and Mitigations

- **CI Security Gate (`aquasecurity/trivy-action`):**
Scans `verdict-api:ci` for `HIGH` and `CRITICAL` vulnerabilities with `ignore-unfixed: true` and `exit-code: "1"`, blocking publication to `ghcr.io` if qualifying vulnerabilities are found. (No pre-existing CVE findings are assumed prior to running the workflow; any findings reported by Trivy should be triaged by upgrading affected base/Python packages or pinning patched versions.)
- **Report Persistence:** 
Trivy writes `trivy-report.json`, and `actions/upload-artifact@v6` runs with `if: always()` so the scan report is preserved as a workflow artifact whether the scan passes or fails.
- **Attack Surface Reduction:** 
Combining a minimal `python:3.12-slim` runtime image, `--no-install-recommends`, non-root `appuser` execution, and `.dockerignore` limits both the number of packages that can contain vulnerabilities and the blast radius if a container process is compromised.