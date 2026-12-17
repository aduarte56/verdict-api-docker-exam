# Arquitecture Decision Record -Verdict-api

## 1. Base Images, Tooling & Build Phases

- **Multi-Stage Build (`build` vs.`final`):** The project is structured
  across four logical build phases—separating the `build` stage from the
  `final` runtime stage so build tools and intermediate steps stay out
  of the final image. A `.dockerignore` file filters out unnecessary
  local files (`.git`, `.venv`, `__pycache__`, secrets/env files,
  tests/docs), and the stack pairs with `qdrant/qdrant:v1.18.2` pinned
  for predictable vector DB behavior.
  - **Phase 1 — Base & Tooling Setup:** Starts with `python:3.12-slim`,
    which was chosen over full `python:3.12` and Alpine for a small
    footprint with full Python compatibility. Applies then targeted
    `apt-get` upgrades for the later Trivy tests to pass, and copies
    `uv` (`ghcr.io/astral-sh/uv:0.9.2`) for fast lockfile installs
    without keeping it in the final image.
    - **Phase 2 — Dependency Installation:** Copies dependencies according
    to `pyproject.toml` and `uv.lock`. Runs
    `uv sync --frozen --no-install-project --no-dev` using
    `UV_PYTHON_DOWNLOADS=never` and
    `--mount=type=cache,target=/root/.cache/uv` in order to install
    exact lockfile versions cached separately from app code.
    - **Phase 3 — Application & Data Sync:** Copies `app/` and `data/` and
    runs `uv sync --frozen --no-dev` so code or data changes reuses the
    cached dependency step and does not install packages again.
  - **Phase 4 — Runtime Image Assembly (`final`):** Starts from a fresh
    `python:3.12-slim`, installs `curl` for the Healthcheck at
    `http://localhost:8000/health`. Creates the `appuser` so that the
    container does not have root privileges. Finally, it sets the cache
    directory, copies the `/app` from `build` with
    `--chown=appuser:appuser`, and runs `uvicorn` as `appuser`.
    
## 2. Storage Persistence Mapping and Rationales

- **Vector database state (`qdrant-storage` → `/qdrant/storage`):**
Uses a named volume to preserve Qdrant indexed vectors across container restarts instead of losing data inside an ephemeral container layer.
- **Hugging Face cache (`hf-cache` + `HF_HOME` → `/home/appuser/.cache/huggingface`):**
Uses a named volume to avoid re-downloading embedding models on every container start, paired with directory for `appuser` to prevent `Permission denied` errors.
- **Test reports (`test-reports` → `/reports`):** 
Uses a named volume so the `tests` container (`--profile test`, querying `http://api:8000` over the Compose network) can write reports to a mounted volume for retrieval.
- **Non-secret runtime config (`.env` + Compose `environment:` → `API_PORT`, `QDRANT_URL`):** 
Externalizes ports and service URLs without hardcoding environment-specific values in `compose.yaml`.

`Compose --profile test down -v` cleans up the test stack
and volumes after test execution so test runs start from a clean state.

## 3. Secret Management Design

- **Application Secrets via Docker Secrets:** Sensitive
  credentials for the stack are declared under
  `secrets:` in `compose.yaml` and mounted into `api` via `secrets:`. They are not
  passed as plain `environment:` variables, reducing
  accidental exposure in `docker inspect`.
- **Registry Authentication via Ephemeral `GITHUB_TOKEN`:** In GitHub
  Actions, authentication to `ghcr.io` uses
  `${{ secrets.GITHUB_TOKEN }}` with explicit least-privilege
  `permissions:` (`contents: read`, `packages: write`). It does not store a long-lived Personal Access Token (PAT) in repository
  secrets.

## 4. Vulnerability Scan Findings and Mitigations

- **CI Security Gate (`aquasecurity/trivy-action`):** Scans
  `verdict-api:ci` for `HIGH` and `CRITICAL` vulnerabilities with
  `ignore-unfixed: true` and `exit-code: "1"`, blocking publication to
  `ghcr.io` if qualifying vulnerabilities are found. 
- **Report Persistence:** Trivy writes `trivy-report.json`, and
  `actions/upload-artifact@v6` runs with `if: always()` so the scan
  report is preserved as a workflow artifact whether the scan passes or
  fails.

