# Functional scope

What ezstack must do, from the course assignment. The GitHub issues break it down into tasks.

## Tenancy and access control

- Administrators create accounts. Each account gets a dedicated namespace with an admin-defined quota: number of VMs and pods, CPU, memory, storage, GPU.
- Users can download a personal kubeconfig from the console, granting exactly the same permissions as the console.
- Users see and manage only their own namespace: no read or write access elsewhere, and no way to change their own quota or permissions. Quota violations surface as clear error messages.
- Network isolation: tenants cannot reach each other's VMs or pods. Incoming traffic is denied by default and users open the ports they need; outgoing traffic is allowed.
- Resource isolation: no tenant can exceed its quota (GPU included) or starve others.
- Administrators see every namespace and can act in any of them.

## Workloads

| OpenStack equivalent | Capability |
|---|---|
| Nova, Glance | Launch a VM from an OS image (at least two available) and an admin-defined flavor (CPU, memory, optional GPU), with an SSH key. Start, stop, restart, delete. |
| Zun, Magnum | Run a standalone pod or a deployment (image, replicas, environment variables, ports). Scale, update, delete. |
| Placement | Request CPU, memory and, when available, a GPU share or other device, for both VMs and containers. |
| Cinder | Create volumes; attach them to and detach them from VMs and containers. |
| Neutron | Open ports (security groups); expose a workload outside the cluster (floating IP). |
| Nova (admin) | Node inventory with resources (including GPUs) and running workloads; one-click VM live migration. |
| Horizon | Web console covering all of the above, showing each VM's and pod's state, address and node in real time. |
