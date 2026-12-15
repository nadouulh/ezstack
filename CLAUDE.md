# CLAUDE.md

Guidance for Claude Code and contributors working in this repository.

## Overview

ezstack turns a Kubernetes cluster into a self-service private cloud, in the spirit of OpenStack. Users sign in to a web console and, within their own tenant, run virtual machines and containers and allocate resources to them (CPU, memory, storage, GPU) without writing YAML or using `kubectl`.

ezstack provides the product layer Kubernetes lacks: a REST API (Quarkus) and a web console (React). Everything else is delegated to Kubernetes and its ecosystem (KubeVirt, CDI…).

## Design principles

- **Kubernetes is the source of truth.** Users, quotas, VMs, containers and volumes are Kubernetes resources, read from the apiserver on every request. The API holds no copy of that state, so it can be restarted or scaled out with no visible difference.
- **Kubernetes enforces authorization.** User requests run under the caller's own Kubernetes identity; only admin actions use the API's. A forged request against another tenant's namespace must be rejected by the apiserver itself, not by ezstack code.
- **Database for technical data only.** If one is used, it stores credentials (hashed), sessions and the audit log, nothing else. It is deployed by the installer and persists across pod restarts.
- **One-command install on a bare cluster.** A cluster with a pod network and nothing else. No manual steps before or after; re-running is safe and creates no duplicates. On completion, the console is reachable and an admin account exists.
- **Justified dependencies.** Kubernetes, Quarkus and React are fixed. Every other component is a choice, justified in an Architecture Decision Record or in the README (see [Working conventions](#working-conventions)).

## Functional scope

### Tenancy and access control

- Administrators create accounts. Each account gets a dedicated namespace with an admin-defined quota: number of VMs and pods, CPU, memory, storage, GPU.
- Users can download a personal kubeconfig from the console, granting exactly the same permissions as the console.
- Users see and manage only their own namespace: no read or write access elsewhere, and no way to change their own quota or permissions. Quota violations surface as clear error messages.
- Network isolation: tenants cannot reach each other's VMs or pods. Incoming traffic is denied by default and users open the ports they need; outgoing traffic is allowed.
- Resource isolation: no tenant can exceed its quota (GPU included) or starve others.
- Administrators see every namespace and can act in any of them.

### Workloads

| OpenStack equivalent | Capability |
|---|---|
| Nova, Glance | Launch a VM from an OS image (at least two available) and an admin-defined flavor (CPU, memory, optional GPU), with an SSH key. Start, stop, restart, delete. |
| Zun, Magnum | Run a standalone pod or a deployment (image, replicas, environment variables, ports). Scale, update, delete. |
| Placement | Request CPU, memory and, when available, a GPU share or other device, for both VMs and containers. |
| Cinder | Create volumes; attach them to and detach them from VMs and containers. |
| Neutron | Open ports (security groups); expose a workload outside the cluster (floating IP). |
| Nova (admin) | Node inventory with resources (including GPUs) and running workloads; one-click VM live migration. |
| Horizon | Web console covering all of the above, showing each VM's and pod's state, address and node in real time. |

## Repository layout

```
api/          Quarkus API (Java 21, Maven, no wrapper: use `mvn`)
front/        React console (Vite, TypeScript, pnpm via `corepack pnpm`, oxlint)
deploy/       Manifests and install.sh (not yet created)
site/         Project landing page (not yet created)
docs/         Documentation
docs/architecture.md  Resource mapping, account provisioning, kubeconfig issuance, installer stages
docs/adr/     Architecture Decision Records, one per cluster component or significant design choice (none yet)
compose.yaml  Run the API and console locally with Docker (console on http://localhost:8000)
Makefile      Local k3d cluster, dev loop, image builds (`make help`)
```

- API: REST routes are served under `/api` (`quarkus.rest.path`); `/q/health` and `/q/metrics` (not yet added) will stay outside that prefix.
- Console: in development, Vite proxies `/api` to `localhost:8080`. In production, nginx (`front/nginx/default.conf.template`) proxies `/api/` to `${API_URL}`, with buffering disabled for SSE.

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

## Architecture

This section, the identity model and `docs/architecture.md` describe the target design, much of which is not built yet. Check the code for what exists.

```
Browser ──> React console ──> Quarkus API (n replicas) ──> kube-apiserver <── user's kubectl
                                      │                           │
                               Database (optional)       Controllers: scheduler, KubeVirt, CDI…
```

- The API never shells out to `kubectl` or `virtctl`. It talks to the kube-apiserver over HTTP using `quarkus-kubernetes-client` (fabric8).
- KubeVirt and CDI types are Java classes generated from their CRDs with fabric8's `java-generator`, not `GenericKubernetesResource`.
- No custom CRDs: a user is a labelled namespace plus RoleBindings (see [Identity and access model](#identity-and-access-model)).
- Real-time updates: the API watches resources with the user's identity and relays them to the console over Server-Sent Events.
- The console and the API share a single external IP (provider to be decided in #71). The console proxies `/api` to the API, so there is no CORS.

### Detailed design

Read the relevant section of [docs/architecture.md](docs/architecture.md) before working on one of these areas, and update it in the same change:

- [Resource mapping](docs/architecture.md#resource-mapping): which Kubernetes resources implement each feature, and what ClusterRole `edit` grants.
- [Account provisioning](docs/architecture.md#account-provisioning): the objects created for each user, in order.
- [Kubeconfig issuance](docs/architecture.md#kubeconfig-issuance): issuing client certificates, and why they cannot be revoked.
- [Installer](docs/architecture.md#installer): the stages of `install.sh`.

Rules that always apply:

- Account provisioning and `install.sh` are safe to re-run: deterministic names and server-side apply.
- Never bind `edit` in `ezstack-images`: tenants could modify or delete the shared images.
- Kubeconfigs hold a client certificate with `CN=<name>`, no organization and a short expiry. The private key is never stored.
- `install.sh` pins component versions and waits for each stage to be ready before the next.

## Identity and access model

Kubernetes has no user object: a user is a name asserted by the credentials of a request. Each ezstack user is such a name. The API asserts it by impersonation, and the user's kubeconfig by a client certificate with `CN=<name>`. Both therefore get the same permissions, from the same RoleBindings.

| Principal | Kubernetes identity | Permissions |
|---|---|---|
| Tenant user (e.g. alice) | User `alice` | ClusterRole `edit` in `tenant-alice`; list and clone images in `ezstack-images` |
| ezstack administrator | An account with the admin role in ezstack. The API checks the role, then acts with its own ServiceAccount | Those of `ezstack-api` |
| API | ServiceAccount `ezstack-api` in `ezstack-system` | Impersonate users; admin actions (namespaces, quotas, RoleBindings, NetworkPolicies, CSRs, and acting in every tenant namespace); read its own configuration in `ezstack-system`. Exact scope: #53 and #106 |
| Tenant workloads | ServiceAccount `default` in `tenant-alice` | Clone images from `ezstack-images` (required to create VMs, see [Account provisioning](docs/architecture.md#account-provisioning)); nothing else |

### Request flow

Sign-in verifies the password hash and opens a session that works on every API replica (mechanism to be decided in #40). For each user request, the API calls the apiserver with `Impersonate-User: alice`. A tenant's namespace is always derived from their identity, never from client input. Only admin endpoints accept a target namespace, after checking the admin role. Apiserver 403 responses (forbidden, quota exceeded) are translated into user-facing messages.

### Security considerations

- **Tenant namespaces are never `privileged`.** With `edit`, a tenant in a `privileged` namespace can run privileged or host-path pods, which amounts to node takeover. virt-launcher pods are admitted under `baseline`: they run as non-root, add only `NET_BIND_SERVICE` and use no host namespaces or host paths. Under `restricted` they are rejected only for lacking a seccomp profile. If a workload ever needs more than `baseline`, treat it as a blocker, not a reason to relax the label.
- The API's `impersonate` permission covers `users` only, never `groups` or `serviceaccounts`. RBAC cannot limit it to ezstack users, so the API must only impersonate the name held in the session, and user names are validated at creation (see [User names](docs/architecture.md#user-names)).
- Client certificates cannot be revoked: keep their lifetime short.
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
- The CNI is Cilium, which enforces NetworkPolicies. #49 tracks the verification: do not assume enforcement works until it is closed.
- Talos enforces the `baseline` Pod Security Standard by default. The `kubevirt` namespace is labelled `privileged` (enforce, audit, warn) because virt-handler runs privileged.
- KubeVirt v1.10.0 is currently installed manually (`kubevirt-operator.yaml`, then `kubevirt-cr.yaml`, both with `--server-side`); this must move into `install.sh`.

Checks still to run on this cluster are tracked as GitHub issues, mainly #86 (cluster differences) and #49 (NetworkPolicy enforcement). Track new ones there, not in this file.

### Local cluster (k3d)

- `make cluster-up` creates a k3d cluster named `ezstack` (one server, two agents, k3s version pinned by `K3S_IMAGE` in the `Makefile`), with traefik, servicelb and local-storage disabled to approximate a bare cluster. `make cluster-reset` recreates it from scratch.
- The project kubeconfig is `.kube/dev.yaml` (load it with `source .envrc`). The `Makefile` exports it; commands run outside `make` do not.
- The local cluster differs from Talos: k3s enforces NetworkPolicies, does not enforce `baseline` Pod Security, and exposes the host's `/dev/kvm`. Isolation and Pod Security behaviour validated locally must be re-validated on Talos.
- Known issues: KubeVirt 1.10 requires a recent k3s (k3d's default is too old), and virt-handler fails with "too many open files" unless the host's `fs.inotify.max_user_instances` is raised to 1024.

## Working conventions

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
- Commit only when asked. Never push, or open remote issues or pull requests, without an explicit request.
