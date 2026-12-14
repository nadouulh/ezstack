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

```mermaid
flowchart LR
    browser[Browser] --> console["React console (nginx)"]
    console -- /api --> api[Quarkus API]
    api --> apiserver[kube-apiserver]
    apiserver <--> controllers["Controllers: KubeVirt, CDI, MetalLB…"]
```

- **Kubernetes is the source of truth**: users, quotas, VMs, containers and
  volumes are Kubernetes resources. The API keeps no copy of them, so it can be
  restarted or scaled out with no visible difference.
- **Permissions are enforced by Kubernetes**: the API acts on behalf of the user
  (impersonation), so a request targeting someone else's space is rejected by
  the apiserver itself.
- **Single origin**: the console serves the pages and proxies `/api` to Quarkus,
  so the browser talks to one address only (no CORS).

## Repository layout

```
api/          REST API (Quarkus, Java 21)
front/        web console (React, TypeScript, Vite)
compose.yaml  runs both locally, for testing without a cluster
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
cd api && mvn quarkus:dev             # API at http://localhost:8080/api
cd front && pnpm install && pnpm dev  # console at http://localhost:5173
```

In development, Vite proxies `/api` to `localhost:8080`, just like nginx does in
production.

### Tests and checks

```bash
cd api && mvn package              # compiles and runs the tests
cd front && pnpm build && pnpm lint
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
| **JVM image rather than native** | Native compilation (GraalVM) cuts startup time and memory but makes builds much slower. Not worth it for an API with a few replicas. |
| **`/api` prefix end to end** | Same URL in the browser, nginx and Quarkus: nothing to rewrite, easier debugging. Quarkus' technical endpoints (`/q/…`) stay separate. |
| **Docker Compose** (local) | Test the console and the API together with one command, without a cluster. |
