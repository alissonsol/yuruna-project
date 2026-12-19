#!/bin/bash
# Version: 2026.12.18
# LICENSEURI https://yuruna.link/license
# Copyright (c) 2019-2026 by Alisson Sol et al.
# GUID: 427b1ccd-aee9-4d65-b218-779819ce91cf
# --- REGION: Initialize environment
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
export NONINTERACTIVE=1

# --- REGION: Resolve guest user
REAL_USER="${SUDO_USER:-$USER}"
REAL_HOME=$(getent passwd "$REAL_USER" | cut -d: -f6)
if [ -z "$REAL_HOME" ]; then
    echo "ERROR: no home directory found for guest user ${REAL_USER}." >&2
    exit 1
fi

# --- REGION: Prepare Kubernetes configuration
sudo chown -R "$REAL_USER:$REAL_USER" "$REAL_HOME/.kube"

mkcert -install 2>/dev/null || true

# --- REGION: Prepare container registry
# The project archive is extracted here even when this entry point is fetched.
. "$REAL_HOME/yuruna/data/work/project/tools/example-workload.sh"
example_registry_prepare
# The component pipeline builds and publishes the image. Deployment creates the certificate.
export YURUNA_EXAMPLE_SELF_SIGNED_CERT=1

# --- REGION: Set resource
echo ""
echo -e "\e[1;36m==== Deploy-Resource ====\e[0m"
cd "$REAL_HOME/yuruna/data/work/project/example"
pwsh "$REAL_HOME/yuruna/framework/automation/Deploy-Resource.ps1" text-to-sql localhost

CONTEXT=$(grep 'clusterDnsPrefix' "$REAL_HOME/yuruna/data/work/project/example/text-to-sql/config/localhost/resources.output.yml" | awk '{print $2}' | tr -d '"')
kubectl config rename-context docker-desktop "localhost-${CONTEXT}" 2>/dev/null || true

# --- REGION: Set component
echo ""
echo -e "\e[1;36m==== Publish-Component ====\e[0m"
pwsh "$REAL_HOME/yuruna/framework/automation/Publish-Component.ps1" text-to-sql localhost
example_prune_build_cache

# --- REGION: Set workload
echo ""
echo -e "\e[1;36m==== Deploy-Workload ====\e[0m"
pwsh "$REAL_HOME/yuruna/framework/automation/Deploy-Workload.ps1" text-to-sql localhost

# --- REGION: Wait for readiness
# See https://yuruna.link/42a76c30-000b
# See https://yuruna.link/42e220c4-0011
echo ""
echo -e "\e[1;36m==== Wait for readiness ====\e[0m"
kubectl wait --for=condition=available deployment/text-to-sql-ui -n text-to-sql --timeout=240s
kubectl wait --for=condition=available deployment/nginx-ingress-ingress-nginx-controller -n ingress-ns --timeout=240s
