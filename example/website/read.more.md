# Website configuration

[Deployment](README.md)

See [architecture.md](https://github.com/alissonsol/yuruna/blob/main/docs/architecture.md) for
the three-phase model and CLI entry points.

<a id="project"></a>

## What this project contains

- **Resources** -- a Kubernetes cluster, a container registry, a public
  IP. OpenTofu outputs `${env:registry_name}.registry_location`,
  `${env:context_name}.frontend_ip`, `${env:context_name}.hostname`.
- **Components** -- a .NET C# website Docker image and the F5 NGINX Ingress
  Controller ([Helm chart](https://docs.f5.com/nginx-ingress-controller/install/helm/)).
- **Workloads** -- the website front end and NGINX ingress. The
  website ingress TLS Secret (`website-tls-secret`) protects traffic to the
  ingress. The website pod TLS Secret (`website-pod-cert`) provides the
  certificate for the application inside the pod.

Each example has a copy of `Example.Build.psm1` beside the Dockerfile.
This copy lets the example run independently.

1. Edit [`tools/Example.Build.psm1`](../../tools/Example.Build.psm1).
2. From the repository root, run `pwsh tools/Sync-ExampleBuildModule.ps1`.
3. To compare the copies, run `pwsh tools/Sync-ExampleBuildModule.ps1 -check`.
4. To test the module without Docker or a registry, run `pwsh tools/Invoke-ExampleBuildTest.ps1`.

## Cloud

The [AWS](config/aws/resources.yml) and [Azure](config/azure/resources.yml) examples set `cluster_version` to `"1.37"`.
Before deployment, make sure that the [AWS region](https://docs.aws.amazon.com/eks/latest/userguide/kubernetes-versions.html) or [Azure region](https://releases.aks.azure.com/) supports this version.
If you have a cluster, examine the OpenTofu plan before you change the version.

On AWS, `component_repositories` in `resources.yml` makes an Amazon ECR repository for each component image.
Use the same `container_prefix` in `config/aws/components.yml` and `config/aws/workloads.yml`.
If you add a component or change the prefix, update `component_repositories` in `config/aws/resources.yml`.
Use the path `<container_prefix>/<project>` for each component.

Use the output of `Deploy-Resource.ps1` to configure DNS for `website_host`.

- On AWS, set the CNAME record to `hostname`.
- On Azure, set the A record to `frontend_ip`.

To test the website without a DNS record, use one of these methods.

- `curl -v http://{frontend_ip} -H 'Host: {website_host}'`
- A temporary entry in `/etc/hosts`.

### Azure

The minimum for each node in the [AKS system pool](https://learn.microsoft.com/en-us/azure/aks/use-system-pools) is 4 vCPUs.
The example uses 3 `Standard_D4s_v5` nodes with 4 vCPUs each.
Before deployment, examine the quota and cost for the region.

The example updates cert-manager in `ingress-ns` and keeps the custom resource definitions.
If you use version 1.21, first install
[1.21.4](https://github.com/cert-manager/cert-manager/releases/tag/v1.21.4) for rollback support from version 1.22.
For HTTP-01 challenges, use the `yuruna-nginx` class in your issuer configuration.

The chart adds an Issuer and a Certificate. From these resources, cert-manager makes the TLS Secret of the ingress.
The certificate is self-signed. Thus a browser does not trust it.
To use a public certification authority, change the Issuer in
[02-certificate-for-ingress.yml](workloads/frontend/website/templates/02-certificate-for-ingress.yml).

- Select a unique name for the registry. Use `azure` in place of `localhost` in the deployment commands.
- If `EXTERNAL-IP` on `nginx-ingress-controller` never appears and events mention
  `Error syncing load balancer: failed to ensure load balancer:
  ensurePublicIPExists ...`, verify `azure-dns-label-name` in the Helm
  deployment matches the `frontend_ip` label (the cluster name).
- If you run `workloads` again, Azure can remove the IP address.
  Lock the resource as shown in [this issue](https://stackoverflow.com/questions/66435282/how-to-make-azure-not-delete-public-ip-when-deleting-service-ingress-controlle).

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Last review: 2026.12.26

Back to [yuruna-project](../../README.md) - [Yuruna](https://yuruna.com)
