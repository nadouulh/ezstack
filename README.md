# ezstack

A self-service private cloud on top of Kubernetes, in the spirit of OpenStack.
Users log in to a web console and, in their own space, launch virtual machines
and containers with the resources they choose (CPU, memory, disk, GPU), without
writing YAML or using `kubectl`.

Project for the DO4 module "Virtualization & High Availability" (2026-2027).

## Installation

> 🚧 Work in progress: the install command (`deploy/install.sh`) does not exist yet.

The goal: a single command on a bare cluster (pod network and nothing else),
safe to re-run without breaking or duplicating anything. When it finishes, the
console is reachable from the school network and an admin account exists.

## Architecture

The React console talks to a Quarkus API, which drives Kubernetes on behalf of each user. Kubernetes stores all the state and enforces the permissions.

- [Functional scope](docs/scope.md): what ezstack must do
- [Architecture](docs/architecture.md): how it does it

## Repository layout

```
api/                  REST API (Quarkus, Java 21, Maven without a wrapper)
front/                web console (React, TypeScript, Vite, pnpm)
deploy/               manifests and install.sh
site/                 presentation page (planned, #90)
docs/scope.md         functional scope
docs/architecture.md  architecture and identity model
docs/adr/             Architecture Decision Records (none yet)
compose.yaml          runs the API and the console locally, without a cluster
Makefile              local k3d cluster, development, checks, images (`make help`)
CLAUDE.md             working rules, for Claude Code and contributors
```

## Development

Requirements: Java 21, Maven, Node 24 and pnpm, Docker.

### Run everything locally (Docker Compose)

```bash
docker compose up --build      # console at http://localhost:8000
docker compose down
```

Compose is for local testing only: the real deployment targets Kubernetes.

### Run each part with live reload

```bash
make dev-api    # API at http://localhost:8080/api
make dev-front  # console at http://localhost:5173
```

The `make` targets run pnpm through corepack. To use your own pnpm instead:
`make dev-front PNPM=pnpm`.

### Tests and checks

```bash
make check-api   # API: format check, lint (PMD), tests, Dockerfile lint (same as CI)
make fmt-api     # API: reformat the code
make check-front # console: format check, lint, typecheck, Dockerfile lint (same as CI)
make fmt-front   # console: reformat the code
```

```bash
make test   # all API tests (the console has none yet)
make lint   # lint the console
mvn -f api test -Dtest=GreetingResourceTest                    # one test class
mvn -f api test -Dtest=GreetingResourceTest#testHelloEndpoint  # one test method
```

### Build the images

```bash
docker build -t <registry>/ezstack-api api
docker build -t <registry>/ezstack-console front
```

Both Dockerfiles compile the code themselves (multi-stage builds): no prior
build step is needed.

## Technical choices

Kubernetes, Quarkus and React are required by the assignment. Everything else:

| Choice | Why |
|---|---|
| **Vite** (console build) | The officially recommended way to start a React project. Instant dev server, and a built-in proxy to forward `/api` to Quarkus locally. |
| **TypeScript** | The objects we handle (VMs, quotas, volumes…) have many fields: typing catches mistakes at compile time instead of in the browser. |
| **pnpm** | Faster and more disk-efficient installs than npm. Its version is pinned in `package.json`, and the lockfile makes builds reproducible. |
| **oxlint** | A linter compatible with ESLint rules, much faster. |
| **nginx** (console image) | Serves the static files and proxies `/api` to the API from the same container: one exposed address, no CORS. Handles real-time updates (SSE) without buffering. |
| **`nginx-unprivileged` image** | nginx runs as non-root and listens on 8080: compliant with Talos' Pod Security policy without exceptions. |
| **Red Hat UBI OpenJDK 21 image** (API) | The image recommended by Quarkus, regularly maintained and patched, with a built-in non-root user (uid 185). |
| **Multi-stage builds** | The final image only contains the build output: no Maven, Node or sources. Smaller images, and a single build path, reproducible on any machine with Docker. |
| **amd64 + arm64 images** | Images run on x86 servers and on ARM machines (Apple Silicon laptops, ARM nodes). The build stages run on the builder's own architecture (`--platform=$BUILDPLATFORM`): Java bytecode and the console's static files are the same everywhere, so only the runtime base image changes and no CPU emulation is needed. |
| **JVM image rather than native** | Native compilation (GraalVM) cuts startup time and memory but makes builds much slower. Not worth it for an API with a few replicas. |
| **`/api` prefix end to end** | Same URL in the browser, nginx and Quarkus: nothing to rewrite, easier debugging. Quarkus' technical endpoints (`/q/…`) stay separate. |
| **Docker Compose** (local) | Test the console and the API together with one command, without a cluster. |
| **GitHub Actions** (CI) | Built into GitHub, where the code and the issues already live: no extra service to run. A single `ci.yaml` workflow: quality jobs first, then image builds that only start when they pass. |
| **google-java-format, AOSP style, through Spotless** (API format) | Formatting is decided by a tool, never discussed in review. The AOSP style keeps the 4-space indentation of the Quarkus code base. Spotless plugs it into Maven: a check for CI and a one-command fix for developers. |
| **PMD, quickstart rule set** (API lint) | Catches common bugs (empty catch blocks, unused code…) with a short, well-known rule set. Checkstyle would overlap with the formatter; Error Prone needs extra JVM flags at compile time. |
| **Prettier** (console format) | The de facto standard formatter for TypeScript and React. oxfmt would match oxlint, but it is still pre-1.0. Configured without semicolons, the style the console already used. |
| **hadolint** (Dockerfiles) | Catches Dockerfile mistakes and bad practices before an image is built. |
| **GitHub Container Registry** (images) | Comes with the repository and the CI token, no extra account. Images are tagged with the commit SHA, so the cluster runs an exact, traceable version. |
