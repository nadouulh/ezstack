#! /bin/sh
# ezstack installer
#   make install                           -> k3d dev cluster (using .kube/dev.yaml config)
#   KUBECONFIG=<path> ./deploy/install.sh  -> Talos cluser

set -euo pipefail

# ---------------- KubeVirt ----------------
KUBEVIRT_RELEASE="v1.10.0"
KUBEVIRT_URL="https://github.com/kubevirt/kubevirt/releases/download/${KUBEVIRT_RELEASE}"

# operator, CRD and the kubevirt namespace
kubectl apply --server-side -f "${KUBEVIRT_URL}/kubevirt-operator.yaml"

# virt-handler runs privileged: also silence Pod Security audit logs and warnings
# on clusters enforcing "baseline" by default (Talos)
kubectl label namespace kubevirt \
  pod-security.kubernetes.io/enforce=privileged \
  pod-security.kubernetes.io/audit=privileged \
  pod-security.kubernetes.io/warn=privileged

# kubevirt CRD must be registered before creating any kubevirt object
kubectl wait --for condition=Established --timeout=60s crd/kubevirts.kubevirt.io

kubectl apply --server-side -f "${KUBEVIRT_URL}/kubevirt-cr.yaml"

# wait until every kubevirt component is deployed and ready
kubectl -n kubevirt wait kv kubevirt --for condition=Available --timeout=10m
