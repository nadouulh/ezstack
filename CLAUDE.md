# CLAUDE.md

Guidance for Claude Code and contributors working in this repository.

## Overview

ezstack turns a Kubernetes cluster into a self-service private cloud, in the spirit of OpenStack. Users sign in to a web console and, within their own tenant, run virtual machines and containers and allocate resources to them (CPU, memory, storage, GPU) without writing YAML or using `kubectl`.

ezstack provides the product layer Kubernetes lacks: a REST API (Quarkus) and a web console (React). Everything else is delegated to Kubernetes and its ecosystem (KubeVirt, CDI, MetalLB…).

## Design principles

- **Kubernetes is the source of truth.** Users, quotas, VMs, containers and volumes are Kubernetes resources, read from the apiserver on every request. The API holds no copy of that state, so it can be restarted or scaled out with no visible difference.
- **Kubernetes enforces authorization.** Requests run under the caller's own Kubernetes identity. A forged request against another tenant's namespace must be rejected by the apiserver itself, not by ezstack code.
- **Database for technical data only.** If one is used, it stores credentials (hashed), sessions and the audit log, nothing else. It is deployed by the installer and persists across pod restarts.
- **One-command install on a bare cluster.** A cluster with a pod network and nothing else. No manual steps before or after; re-running is safe and creates no duplicates. On completion, the console is reachable and an admin account exists.
- **Justified dependencies.** Kubernetes, Quarkus and React are fixed. Every other component is a choice, recorded in an Architecture Decision Record under `docs/adr/` with the alternatives considered (see [Working conventions](#working-conventions)).

## Functional scope

### Tenancy and access control

- Administrators create accounts. Each account gets a dedicated namespace with an admin-defined quota: number of VMs and pods, CPU, memory, storage, GPU.
- Users can download a personal kubeconfig from the console, granting exactly the same permissions as the console.
- Users see and manage only their own namespace: no read or write access elsewhere, and no way to change their own quota or permissions. Quota violations surface as clear error messages.
- Network isolation: tenants cannot reach each other's VMs or pods. Traffic is denied by default; users open the ports they need.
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
docs/adr/     Architecture Decision Records, one per dependency or design choice
compose.yaml  Run the API and console locally with Docker (console on http://localhost:8000)
Makefile      Local k3d cluster, dev loop, image builds (`make help`)
```

- API: REST routes are served under `/api` (`quarkus.rest.path`); `/q/health` and `/q/metrics` stay outside that prefix.
- Console: in development, Vite proxies `/api` to `localhost:8080`. In production, nginx (`front/nginx/default.conf.template`) proxies `/api/` to `${API_URL}`, with buffering disabled for SSE.

## Architecture

```
Browser ──> React console ──> Quarkus API (n replicas) ──> kube-apiserver <── user's kubectl
                                      │                           │
                               Database (optional)       Controllers: scheduler, KubeVirt, CDI, MetalLB…
```

- The API never shells out to `kubectl` or `virtctl`. It talks to the kube-apiserver over HTTP using `quarkus-kubernetes-client` (fabric8).
- KubeVirt and CDI types are Java classes generated from their CRDs with fabric8's `java-generator`, not `GenericKubernetesResource`.
- No custom CRDs: a user is a labelled namespace plus a ServiceAccount (see [Identity and access model](#identity-and-access-model)).
- Real-time updates: the API consumes Kubernetes watches and relays them to the console over Server-Sent Events.
- The console and the API share a single external IP (MetalLB). The console proxies `/api` to the API, so there is no CORS.

### Resource mapping

| Feature | Kubernetes resources |
|---|---|
| User | Namespace `tenant-<name>` labelled `ezstack.io/user=<name>` and `pod-security.kubernetes.io/enforce=baseline`; ServiceAccount `<name>`; ResourceQuota; LimitRange; RoleBinding of the ServiceAccount to ClusterRole `edit`; default-deny NetworkPolicy with a DNS exception |
| Flavor | `VirtualMachineClusterInstancetype`, managed by administrators |
| OS image | CDI `DataSource` in namespace `ezstack-images`, cloned into the tenant namespace through `dataVolumeTemplates` |
| SSH key | cloud-init user data |
| Start / stop / restart | `PUT /apis/subresources.kubevirt.io/v1/namespaces/{ns}/virtualmachines/{name}/{start,stop,restart}`, or patch `spec.runStrategy` (`Always` / `Halted`) |
| Live migration | `VirtualMachineInstanceMigration` |
| Volume | PersistentVolumeClaim or DataVolume |
| Security group | NetworkPolicy |
| Floating IP | Service of type `LoadBalancer` (address assigned by MetalLB) |
| Quota | ResourceQuota on `requests.cpu`, `requests.memory`, `requests.storage`, the GPU resource, `pods`, `count/virtualmachines.kubevirt.io`, `persistentvolumeclaims`, `services.loadbalancers` and `services.nodeports`. Quotas account for the whole virt-launcher pod, including hypervisor overhead. A LimitRange supplies default requests, without which pods that omit them are rejected by the quota. |

What ClusterRole `edit` grants once KubeVirt and CDI aggregate into it (checked against KubeVirt v1.10.0 and CDI v1.67.0):

- **Granted:** full management of pods, deployments, services, PVCs and NetworkPolicies; VirtualMachines and their lifecycle subresources (start, stop, restart, console, VNC, port-forward, volume hot-plug); DataVolumes, plus `create` on `datavolumes/source` (cloning); creating ServiceAccount tokens and impersonating ServiceAccounts within the namespace.
- **Read-only:** ResourceQuotas, LimitRanges and VirtualMachineInstanceMigrations. Tenants cannot change their limits, and live migration stays an administrator action.
- **Not granted:** Roles and RoleBindings, so tenants cannot change their own permissions.
- `edit` also lists cluster-scoped resources (e.g. `virtualmachineclusterinstancetypes`). They have no effect here because a RoleBinding only grants namespaced resources within its namespace.

## Identity and access model

Kubernetes has no user object: a user is a name asserted by a certificate or a token. ezstack represents each person as a ServiceAccount, which can be labelled, listed and deleted. Client certificates are not used because Kubernetes cannot revoke them.

| Principal | Kubernetes identity | Permissions |
|---|---|---|
| Tenant user (e.g. alice) | ServiceAccount `alice` in `tenant-alice` | ClusterRole `edit` bound in `tenant-alice`; clone access to `ezstack-images` |
| ezstack administrator | ServiceAccount `ezstack-admin` in `ezstack-system` | Cluster-wide binding (see [Open questions](#open-questions)) |
| API | ServiceAccount `ezstack-api` in `ezstack-system` | Impersonate `ezstack-admin` (Role in `ezstack-system`, `impersonate` on `serviceaccounts` restricted by `resourceNames`, created by the installer) and each tenant's ServiceAccount (RoleBinding per tenant namespace, see step 6 below); read Secrets in `ezstack-system`; nothing else |
| Tenant workloads | ServiceAccount `default` in `tenant-alice` | None |

### Account provisioning

Performed by the API while impersonating `ezstack-admin`:

1. Namespace `tenant-alice`, labelled `ezstack.io/user=alice` and `pod-security.kubernetes.io/enforce=baseline` (set explicitly rather than relying on the cluster default).
2. ServiceAccount `alice` with `automountServiceAccountToken: false`.
3. ResourceQuota and LimitRange.
4. Default-deny NetworkPolicy (ingress), plus a rule allowing DNS.
5. RoleBinding: ServiceAccount `alice` → ClusterRole `edit`.
6. RoleBinding: ServiceAccount `ezstack-api` → ClusterRole `ezstack-impersonator` (`impersonate` on `serviceaccounts`). Scoped to this namespace, it lets the API act as `alice` but not as any system ServiceAccount.
7. RoleBinding in `ezstack-images`: ServiceAccount `alice` → Role `ezstack-image-consumer` (`create` on `datavolumes/source`, `get` on `datasources`). Never bind `edit` there: tenants would be able to modify or delete the shared images.
8. Secret `ezstack-system/cred-alice` holding the bcrypt password hash (or a database row, if a database is used).

Names are deterministic and every write is a server-side apply, so re-running provisioning completes a partially created account. Deleting an account removes the namespace (invalidating all of the ServiceAccount's tokens), the RoleBinding in `ezstack-images` and the credentials Secret.

### Request flow

Sign-in verifies the password hash and returns a JWT signed by the API (signing key stored in a Secret) with `sub=alice`. Each subsequent request verifies the JWT and calls the apiserver with `Impersonate-User: system:serviceaccount:tenant-alice:alice`. A tenant's namespace is always derived from their identity, never from client input. Apiserver 403 responses (forbidden, quota exceeded) are translated into user-facing messages.

### Kubeconfig issuance

1. Impersonating `alice`, create a Secret `kubeconfig-<id>` in `tenant-alice`, then call `POST /api/v1/namespaces/tenant-alice/serviceaccounts/alice/token` with `expirationSeconds` and a `boundObjectRef` to that Secret.
2. Read `status.expirationTimestamp`: the apiserver may grant a different lifetime than requested.
3. Assemble the kubeconfig: external apiserver URL (recorded by `install.sh` in a ConfigMap), cluster CA from the `kube-root-ca.crt` ConfigMap, the token, and `tenant-alice` as the default namespace.
4. Revoking a kubeconfig deletes its Secret; listing issued kubeconfigs lists those Secrets.

### Security considerations

- **Tenant namespaces are never `privileged`.** With `edit`, a tenant in a `privileged` namespace can run privileged or host-path pods, which amounts to node takeover. virt-launcher pods are admitted under `baseline`: they run as non-root, add only `NET_BIND_SERVICE` and use no host namespaces or host paths. Under `restricted` they are rejected only for lacking a seccomp profile. If a workload ever needs more than `baseline`, treat it as a blocker, not a reason to relax the label.
- ClusterRole `edit` can create tokens for, and impersonate, any ServiceAccount in its namespace. Never place a ServiceAccount more privileged than the tenant in a tenant namespace.
- Tenants can edit or delete NetworkPolicies in their own namespace, including the default-deny one. Isolation therefore rests on each namespace's **ingress** policy: a tenant can only open their own namespace, never reach into another. Default-deny must cover ingress; egress rules are a convenience, not a security boundary.
- Cluster-wide scarce resources (MetalLB addresses, node ports) must be capped by quota (`services.loadbalancers`, `services.nodeports`): `edit` lets tenants create Services of any type.
- Never create legacy token Secrets (`kubernetes.io/service-account-token`): they do not expire.
- The API can act as the administrator, so compromising it compromises the cluster. Its RBAC restrictions primarily guard against bugs that would make it act under the wrong identity.

## Installer

`install.sh` installs components in dependency order:

1. NetworkPolicy enforcement
2. MetalLB and its address pool
3. Storage
4. KubeVirt
5. CDI
6. Flavors and OS images
7. Database (if used)
8. API, console and the initial admin account

Every stage uses `kubectl apply --server-side` and waits for readiness (`kubectl wait`) before the next one, since CRDs must exist before the objects that use them. Component versions are pinned in the script. The admin account is created only if it does not already exist.

## Development environment

Two clusters are in use. Before running any `kubectl` command, confirm which one it targets (`kubectl config current-context`, `kubectl get nodes`).

### Target cluster (Talos Linux)

- Nodes have no SSH access; all management goes through `talosctl` and `kubectl`. Credentials live outside the repository: export `KUBECONFIG` and `TALOSCONFIG` to point at them.
- Talos enforces the `baseline` Pod Security Standard by default. The `kubevirt` namespace is labelled `privileged` (enforce, audit, warn) because virt-handler runs privileged.
- KubeVirt v1.10.0 is currently installed manually (`kubevirt-operator.yaml`, then `kubevirt-cr.yaml`, both with `--server-side`); this must move into `install.sh`.

Pending verification:

- KubeVirt readiness: `kubectl -n kubevirt wait kv kubevirt --for condition=Available --timeout=10m`.
- Hardware virtualization: `kubectl describe nodes | grep -E '^Name:|devices.kubevirt.io/kvm'`. If the resource is missing or zero, enable `spec.configuration.developerConfiguration.useEmulation: true` in the KubeVirt CR as a stopgap (functional but slow).
- NetworkPolicy enforcement: Talos ships Flannel by default, which does not enforce NetworkPolicies. Check with `kubectl get pods -n kube-system` and `talosctl version`.
- Available storage classes: `kubectl get sc`.
- Pod Security: virt-launcher passes `baseline` on k3d (same KubeVirt version); confirm on Talos with a CirrOS VM (containerDisk `quay.io/kubevirt/cirros-container-disk-demo`) in a fresh namespace labelled `pod-security.kubernetes.io/enforce=baseline`. A rejection shows as a PodSecurity error in `kubectl describe vmi`.

### Local cluster (k3d)

- `make cluster-up` creates a k3d cluster named `ezstack` (one server, two agents, k3s version pinned by `K3S_IMAGE` in the `Makefile`), with traefik, servicelb and local-storage disabled to approximate a bare cluster. `make cluster-reset` recreates it from scratch.
- The project kubeconfig is `.kube/dev.yaml` (load it with `source .envrc`). The `Makefile` exports it; commands run outside `make` do not.
- The local cluster differs from Talos: k3s enforces NetworkPolicies, does not enforce `baseline` Pod Security, and exposes the host's `/dev/kvm`. Isolation and Pod Security behaviour validated locally must be re-validated on Talos.
- Known issues: KubeVirt 1.10 requires a recent k3s (k3d's default is too old), and virt-handler fails with "too many open files" unless the host's `fs.inotify.max_user_instances` is raised to 1024.

## Open questions

These need an explicit decision from the maintainer; do not settle them unilaterally. Once decided, each one is recorded as an ADR.

- **Administrator privileges:** bind `ezstack-admin` to `cluster-admin` (simpler) or to a dedicated ClusterRole (least privilege).
- **Storage:** live migration requires ReadWriteMany volumes. Candidates: NFS CSI (requires the `nolock` mount option on Talos, which lacks `rpc.statd`), Longhorn (requires Talos system extensions), local-path (no RWX). CDI additionally needs local-path for scratch space.
- **NetworkPolicy enforcement:** keep Flannel and add `kube-network-policies` (plain `kubectl apply`), or switch to Cilium (requires Talos machine configuration).
- **Pod Security level for tenants:** `baseline` (works today) or `restricted`, which needs KubeVirt to give virt-launcher a seccomp profile (`spec.configuration.seccompConfiguration` in the KubeVirt CR) and tenants' own pods to comply.
- **Database:** PostgreSQL, or none (password hashes in Secrets, stateless JWT sessions).
- **Bare-cluster scope:** whether node-level Talos configuration (system extensions, CNI, nested virtualization) may be assumed, or must be handled by `install.sh`.

## Working conventions

- Explain the reasoning behind a change, not just the change; every design choice must be defensible. When introducing a new tool or concept, describe it in two or three sentences.
- Ask before any command that mutates cluster state (`apply`, `create`, `delete`, `patch`, `label`, `talosctl apply-config`, `upgrade`…). Read-only commands (`get`, `describe`, `logs`, `auth can-i`) need no confirmation.
- Anything installed on a cluster must be captured in `deploy/` and applied through `install.sh`. No manual, non-reproducible installs.
- Verify permissions with `kubectl auth can-i <verb> <resource> -n <namespace> --as=<identity>`.
- Record every dependency and significant design choice as an ADR in `docs/adr/`, named `NNNN-short-title.md` (e.g. `0001-kubevirt-for-virtual-machines.md`), numbered sequentially. Sections: **Status** (Proposed, Accepted, Superseded by ADR-NNNN), **Context**, **Decision**, **Alternatives considered** (with the reason each was rejected), **Consequences**. The README links to the ADRs rather than repeating the rationale. Do not rewrite an accepted ADR to change the decision: add a new ADR that supersedes it.
- Write the README and documentation in English.
- Commit only when asked. Never push, or open remote issues or pull requests, without an explicit request.
