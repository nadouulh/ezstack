# Architecture details

How ezstack maps its features to Kubernetes resources, provisions accounts, issues kubeconfigs and installs itself. The design principles, identity model and security rules these details must respect are in [CLAUDE.md](../CLAUDE.md); the reasons behind each choice go in ADRs, under `docs/adr/`.

## Resource mapping

| Feature | Kubernetes resources |
|---|---|
| User | Kubernetes user `<name>` (no object of its own), represented by namespace `tenant-<name>` labelled `ezstack.io/user=<name>` and `pod-security.kubernetes.io/enforce=baseline` (level to be confirmed in #107); ResourceQuota; LimitRange; RoleBinding of the user to ClusterRole `edit`; NetworkPolicy denying all ingress by default |
| Flavor | `VirtualMachineClusterInstancetype`, managed by administrators |
| OS image | CDI `DataSource` in namespace `ezstack-images`, cloned into the tenant namespace through `dataVolumeTemplates` |
| SSH key | cloud-init user data |
| Start / stop / restart | `PUT /apis/subresources.kubevirt.io/v1/namespaces/{ns}/virtualmachines/{name}/{start,stop,restart}`, or patch `spec.runStrategy` (`Always` / `Halted`) |
| Live migration | `VirtualMachineInstanceMigration` |
| Volume | PersistentVolumeClaim or DataVolume |
| Security group | NetworkPolicy ingress rules, on top of the default deny |
| Floating IP | Service of type `LoadBalancer` (address provider to be decided in #71) |
| Quota | ResourceQuota on `requests.cpu`, `requests.memory`, `requests.storage`, the GPU resource, `pods`, `count/virtualmachines.kubevirt.io`, `persistentvolumeclaims`, `services.loadbalancers` and `services.nodeports`. Quotas account for the whole virt-launcher pod, including hypervisor overhead. A LimitRange supplies default requests, without which pods that omit them are rejected by the quota. |

What ClusterRole `edit` grants once KubeVirt and CDI aggregate into it (checked against KubeVirt v1.10.0 and CDI v1.67.0):

- **Granted:** full management of pods, deployments, services, PVCs and NetworkPolicies; VirtualMachines and their lifecycle subresources (start, stop, restart, console, VNC, port-forward, volume hot-plug); DataVolumes, plus `create` on `datavolumes/source` (cloning); creating ServiceAccount tokens and impersonating ServiceAccounts within the namespace.
- **Read-only:** ResourceQuotas, LimitRanges and VirtualMachineInstanceMigrations. Tenants cannot change their limits, and live migration stays an administrator action.
- **Not granted:** Roles and RoleBindings, so tenants cannot change their own permissions.
- **Flavors:** tenants can list `virtualmachineclusterinstancetypes`, but not through `edit`: a RoleBinding never grants cluster-scoped resources. KubeVirt itself binds ClusterRole `instancetype.kubevirt.io:view` to every authenticated user.
- **OS images:** `edit` in the tenant namespace gives no access to `ezstack-images`. That comes from step 5 of [Account provisioning](#account-provisioning).

## Account provisioning

Performed by the API with its own ServiceAccount, `ezstack-api`:

1. Namespace `tenant-alice`, labelled `ezstack.io/user=alice` and `pod-security.kubernetes.io/enforce=baseline` (set explicitly rather than relying on the cluster default).
2. ResourceQuota and LimitRange.
3. NetworkPolicy denying all ingress by default. Egress stays open, so VMs and pods can reach the internet (package installs, for example) and DNS needs no exception.
4. RoleBinding in `tenant-alice`: user `alice` → ClusterRole `edit`.
5. RoleBinding in `ezstack-images`, with two subjects → Role `ezstack-image-consumer` (`create` on `datavolumes/source`, `get` and `list` on `datasources`). Never bind `edit` there: tenants would be able to modify or delete the shared images.
   - User `alice`, to list the images and clone them directly.
   - ServiceAccount `default` of `tenant-alice`, to create VMs from an image. For `dataVolumeTemplates`, KubeVirt checks the clone permission of the VM's ServiceAccount (`default` unless the VM sets another), not of the user who created the VM.
6. Credentials: the password hash (bcrypt or argon2), in a Secret in `ezstack-system` or in a database (#40).

Names are deterministic and every write is a server-side apply, so re-running provisioning completes a partially created account. Deleting an account removes the namespace, the RoleBinding in `ezstack-images` and the credentials. Certificates already issued still authenticate, but no longer grant access to anything.

### User names

The name becomes a Kubernetes user name and part of the namespace name, so the API validates it before creating anything:

- A DNS label (lowercase letters, digits and hyphens, starting and ending with a letter or digit) of at most 56 characters, since `tenant-<name>` is limited to 63. This also excludes `:`, and with it every `system:` identity.
- Not the name of an existing cluster user, such as `kubernetes-admin`: the ezstack user would share its permissions.

A user may be called `default`: users are not ServiceAccounts, so the name does not collide with the ServiceAccount `default` that workloads run under.

## Kubeconfig issuance

Performed by the API with its own ServiceAccount:

1. Generate a private key in memory. It is returned in the kubeconfig and never stored.
2. Create a CertificateSigningRequest with `CN=alice` and no organization (an organization would become a group), `signerName: kubernetes.io/kube-apiserver-client`, usage `client auth`, and an `expirationSeconds`.
3. Approve it, wait for `status.certificate`, and read the expiry from the certificate: the signer may grant a shorter lifetime than requested.
4. Assemble the kubeconfig: external apiserver URL (recorded by `install.sh` in a ConfigMap in `ezstack-system`), cluster CA from the `kube-root-ca.crt` ConfigMap of the same namespace, the certificate and key, and `tenant-alice` as the default namespace.

`ezstack-api` needs `get` on those two ConfigMaps, through a Role in `ezstack-system` restricted by `resourceNames`.

Kubernetes cannot revoke a client certificate. A leaked kubeconfig works until it expires, so keep the lifetime short. The only way to cut it off earlier is to remove the user's RoleBindings, which also blocks their console access. Recreating a deleted account under the same name gives its unexpired certificates access again.

## Installer

`install.sh` installs components in dependency order:

1. NetworkPolicy enforcement, only if #49 shows that a cluster lacks it
2. LoadBalancer IP provider and its address pool (#71, #72)
3. Storage: local-path (#22), then the ReadWriteMany backend (#79, #80)
4. KubeVirt (#3)
5. CDI (#23)
6. GPU device plugin, skipped when no node has a GPU (#83)
7. Instance types (flavors) and OS images (#25, #24)
8. Database, if used (#40, #41)
9. API, console and the initial admin account (#21, #45)

Every stage uses `kubectl apply --server-side` and waits for readiness (`kubectl wait`) before the next one, since CRDs must exist before the objects that use them. Component versions are pinned in the script. The admin account is created only if it does not already exist.
