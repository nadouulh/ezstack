# CLAUDE.md

Guidance for Claude Code and contributors working in this repository.

## Overview

ezstack turns a Kubernetes cluster into a self-service private cloud, in the spirit of OpenStack. It is a REST API (Quarkus) and a web console (React) on top of Kubernetes, KubeVirt and CDI.

## Where to find things

Each topic is written in one place only. Update it there, in the same change as the code, and link to it instead of repeating it.

- [README.md](README.md): presentation, installation, development commands, tooling choices.
- [docs/scope.md](docs/scope.md): the features ezstack must provide.
- [docs/architecture.md](docs/architecture.md): the design. Read the relevant section first:
  - any API work: [Design principles](docs/architecture.md#design-principles) and [Components](docs/architecture.md#components)
  - authentication, permissions or admin features: [Identity and access model](docs/architecture.md#identity-and-access-model)
  - a feature backed by Kubernetes resources: [Resource mapping](docs/architecture.md#resource-mapping)
  - user accounts: [Account provisioning](docs/architecture.md#account-provisioning)
  - kubeconfigs: [Kubeconfig issuance](docs/architecture.md#kubeconfig-issuance)
  - `install.sh`: [Installer](docs/architecture.md#installer)

## Repository layout

```
api/          Quarkus API (Java 21, Maven, no wrapper: use `mvn`)
front/        React console (Vite, TypeScript, pnpm via `corepack pnpm`, oxlint)
deploy/       Manifests and install.sh
site/         Presentation page (planned, #90)
docs/         Documentation
docs/scope.md  Functional scope: tenancy, access control, workloads
docs/architecture.md  Resource mapping, account provisioning, kubeconfig issuance, installer stages
docs/adr/     Architecture Decision Records, one per cluster component or significant design choice (none yet)
compose.yaml  Run the API and console locally with Docker (console on http://localhost:8000)
Makefile      Local k3d cluster, dev loop, image builds (`make help`)
```

## Commands

```bash
make dev-api      # API with live reload on http://localhost:8080
make dev-front    # Console with live reload on http://localhost:5173
make test         # All API tests (the console has none yet)
make lint         # Lint the console

make fmt-api      # Format the API code (Spotless)
make fmt-front    # Format the console code (Prettier)
make check-api    # API CI checks: format, PMD, tests, Dockerfile lint (needs Docker)
make check-front  # Console CI checks: format, lint, typecheck, Dockerfile lint (needs Docker)

cd api && mvn test -Dtest=GreetingResourceTest                    # one test class
cd api && mvn test -Dtest=GreetingResourceTest#testHelloEndpoint  # one test method
```

Before finishing a change, run `make check-api` or `make check-front` for the side you touched: CI (`.github/workflows/ci.yaml`) runs the same checks.

## Design rules

- Account provisioning and `install.sh` are safe to re-run: deterministic names and server-side apply.
- Never bind `edit` in `ezstack-images`: tenants could modify or delete the shared images.
- Kubeconfigs hold a client certificate with `CN=<name>`, no organization and a short expiry, since Kubernetes cannot revoke it. The private key is never stored.
- `install.sh` pins component versions and waits for each stage to be ready before the next.

## Code rules

- Every endpoint gets its Kubernetes client from one single place, so that switching to impersonation changes only that place (#5, #52).
- The whole API uses one JSON error format, which also translates apiserver errors (#13).
- Java classes generated from CRDs are built by Maven and never committed (#7).
- API tests use the Quarkus Kubernetes mock server (`@WithKubernetesTestServer`), never a real cluster (#5).

## Security considerations

- **Tenant namespaces are never `privileged`.** With `edit`, a tenant in a `privileged` namespace can run privileged or host-path pods, which amounts to node takeover. virt-launcher pods are admitted under `baseline`: they run as non-root, add only `NET_BIND_SERVICE` and use no host namespaces or host paths. Under `restricted` they are rejected only for lacking a seccomp profile. If a workload ever needs more than `baseline`, treat it as a blocker, not a reason to relax the label.
- The API's `impersonate` permission covers `users` only, never `groups` or `serviceaccounts`. RBAC cannot limit it to ezstack users, so the API must only impersonate the name held in the session, and user names are validated at creation (see [User names](docs/architecture.md#user-names)).
- To create the tenants' RoleBindings, the API needs the `bind` verb on the roles concerned. Restrict it with `resourceNames` to `edit` and `ezstack-image-consumer`.
- ClusterRole `edit` can create tokens for, and impersonate, any ServiceAccount in its namespace. Never place a ServiceAccount more privileged than the tenant in a tenant namespace.
- Tenants can edit or delete NetworkPolicies in their own namespace, including the default-deny one. Isolation therefore rests on each namespace's **ingress** policy: a tenant can only open their own namespace, never reach into another. Egress stays open so that workloads can reach the internet. Restricting it would not protect anything, since tenants could lift the restriction themselves.
- Tenant workloads can therefore reach any Service in the cluster that accepts them. `ezstack-system` needs its own default-deny ingress policy, opening only the console, and the API and database to the pods that use them.
- Cluster-wide scarce resources (LoadBalancer addresses, node ports) must be capped by quota (`services.loadbalancers`, `services.nodeports`): `edit` lets tenants create Services of any type.
- Never create legacy token Secrets (`kubernetes.io/service-account-token`): they do not expire.
- Admin actions run under the API's own ServiceAccount, and it can impersonate any user, so compromising the API compromises every tenant. Keep its RBAC to what #53 lists.

## Development environment

Two clusters are in use. Before running any `kubectl` command, confirm which one it targets (`kubectl config current-context`, `kubectl get nodes`).

### Target cluster (Talos Linux)

- Nodes have no SSH access; all management goes through `talosctl` and `kubectl`. Credentials live outside the repository: export `KUBECONFIG` and `TALOSCONFIG` to point at them.
- The CNI is Cilium, already installed. #49 tracks the enforcement test and the ADR: do not rely on NetworkPolicies there until it is closed.
- Talos enforces the `baseline` Pod Security Standard by default. The `kubevirt` namespace is labelled `privileged` (enforce, audit, warn) because virt-handler runs privileged.
- KubeVirt is installed by `deploy/install.sh` (#109).

Checks still to run on this cluster are tracked as GitHub issues, mainly #86 (cluster differences) and #49 (NetworkPolicy enforcement). Track new ones there, not in this file.

### Local cluster (k3d)

- `make cluster-up` creates a k3d cluster named `ezstack` (one server, two agents, k3s version pinned by `K3S_IMAGE` in the `Makefile`), with traefik, servicelb and local-storage disabled to approximate a bare cluster. `make cluster-reset` recreates it from scratch.
- The project kubeconfig is `.kube/dev.yaml` (load it with `source .envrc`). The `Makefile` exports it; commands run outside `make` do not.
- The local cluster differs from Talos: k3s enforces NetworkPolicies, does not enforce `baseline` Pod Security, and exposes the host's `/dev/kvm`. Isolation and Pod Security behaviour validated locally must be re-validated on Talos.
- Known issues: KubeVirt 1.10 requires a recent k3s (k3d's default is too old), and virt-handler fails with "too many open files" unless the host's `fs.inotify.max_user_instances` is raised to 1024.

## Working conventions

- Work is driven by GitHub issues. Before starting one, read it, the issues it depends on and its definition of done (`gh issue view <number>`). If an issue conflicts with the docs, the issue wins: fix the docs in the same change.
- Explain the reasoning behind a change, not just the change; every design choice must be defensible. When introducing a new tool or concept, describe it in two or three sentences.
- Commands that mutate cluster state (`apply`, `create`, `delete`, `patch`, `label`, `talosctl apply-config`, `upgrade`…):
  - **Local k3d cluster:** no confirmation needed once `kubectl config current-context` returns `k3d-ezstack`. Check it in the same shell command as the change, since `KUBECONFIG` may not persist between commands. This includes `make cluster-reset`.
  - **Talos, or any other context:** always ask first.
  - Read-only commands (`get`, `describe`, `logs`, `auth can-i`) never need confirmation.
- Anything ezstack needs on a cluster must be captured in `deploy/` and applied through `install.sh`. No manual, non-reproducible installs. Throwaway experiments on the local k3d cluster are exempt, but nothing may depend on them.
- Verify permissions with `kubectl auth can-i <verb> <resource> -n <namespace> --as=<identity>`.
- Open design questions are GitHub issues titled "Decide…" (`gh issue list --search "Decide in:title"`). Check them before making a design choice, and do not settle one unilaterally: it needs the maintainer's explicit decision, then an ADR.
- Justify development tooling (formatters, linters, CI, build tools) with a row in the README's "Technical choices" table; no ADR needed.
- Record every component installed on the cluster and every significant design choice as an ADR in `docs/adr/`, named `NNNN-short-title.md` (e.g. `0001-kubevirt-for-virtual-machines.md`), numbered sequentially. Sections: **Status** (Proposed, Accepted, Superseded by ADR-NNNN), **Context**, **Decision**, **Alternatives considered** (with the reason each was rejected), **Consequences**. The README gives each one a one-line reason and links to the ADR for the rest. Do not rewrite an accepted ADR to change the decision: add a new ADR that supersedes it.
- Write the README and documentation in English.
- Commit messages follow `type(scope): message`, with an optional scope (`feat(front): …`, `ci: …`, `docs: …`). Branches are named `type/short-name` (`feat/add-ci`) and merged into `main` through a pull request.
- Commit only when asked. Never push, or open remote issues or pull requests, without an explicit request.
