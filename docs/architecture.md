# Architecture details

How ezstack maps its features to Kubernetes resources, provisions accounts, issues kubeconfigs and installs itself. The design principles, identity model and security rules these details must respect are in [CLAUDE.md](../CLAUDE.md); the reasons behind each choice are in the [ADRs](adr/).

## Resource mapping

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

## Account provisioning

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

## Kubeconfig issuance

1. Impersonating `alice`, create a Secret `kubeconfig-<id>` in `tenant-alice`, then call `POST /api/v1/namespaces/tenant-alice/serviceaccounts/alice/token` with `expirationSeconds` and a `boundObjectRef` to that Secret.
2. Read `status.expirationTimestamp`: the apiserver may grant a different lifetime than requested.
3. Assemble the kubeconfig: external apiserver URL (recorded by `install.sh` in a ConfigMap), cluster CA from the `kube-root-ca.crt` ConfigMap, the token, and `tenant-alice` as the default namespace.
4. Revoking a kubeconfig deletes its Secret; listing issued kubeconfigs lists those Secrets.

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
