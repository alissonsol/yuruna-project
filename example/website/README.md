<a id="42916cfc-0001"></a>

# Yuruna website example

A software container runs the .NET website in Kubernetes.
The container image contains the C# application and its dependencies.

<a id="42916cfc-0002"></a>

## Deploy

1. Find `TO-SET` in `config/<cloud>/*.yml`.
2. Use the [Cloud](#cloud) section to set the necessary values.
3. Read the Connectivity section in [Workarounds and FAQ](https://github.com/alissonsol/yuruna/blob/main/docs/workarounds.md).
4. In `pwsh`, set `$website` to the full path of the `example/website/` directory.
5. Go to `framework/automation/` in the Yuruna checkout.
6. Run the commands in the sequence that follows.

```shell
./Deploy-Resource.ps1  $website localhost
./Publish-Component.ps1 $website localhost
./Deploy-Workload.ps1  $website localhost
```

See [architecture.md](https://github.com/alissonsol/yuruna/blob/main/docs/architecture.md) for
the three-phase model and CLI entry points.

<a id="42916cfc-0003"></a>

## What this project contains

- **Resources** -- a Kubernetes cluster, a container registry, a public
  IP. OpenTofu outputs `${env:registryName}.registryLocation`,
  `${env:contextName}.frontendIP`, `${env:contextName}.hostname`.
- **Components** -- a .NET C# website Docker image and the NGINX Ingress
  Controller ([Helm chart](https://kubernetes.github.io/ingress-nginx/deploy/#using-helm)).
- **Workloads** -- the website front end and NGINX ingress. The
  website ingress TLS Secret (`website-tls-secret`) protects traffic to the
  ingress. The website pod TLS Secret (`website-pod-cert`) provides the
  certificate for the application inside the pod.

<a id="42916cfc-0004"></a>

## Validation

- Open the endpoint printed after publishing workloads.
- `kubectl get services --all-namespaces`
- `kubectl get events --all-namespaces`

The certificate and image-seeding wrappers use `Example.Build.psm1`, bundled
beside the Dockerfile so this build context remains independent. Edit its
canonical source at [`tools/Example.Build.psm1`](../../tools/Example.Build.psm1),
then run `pwsh tools/Sync-ExampleBuildModule.ps1` from the repository root.
Use `-Check` to detect drift and `pwsh tools/Invoke-ExampleBuildTest.ps1` for isolated
helper tests that do not contact Docker or a registry.

<a id="42916cfc-0005"></a>

## Cloud

Before `Deploy-Workload.ps1`, confirm the `yrn42website-domain` DNS entry
(e.g. `www.yrn42.com`) points to the `frontendIP` that `Deploy-Resource.ps1`
output. Alternatives:

- `curl -v http://{frontendIP} -H 'Host: {yrn42website-domain}'`
- A temporary entry in `/etc/hosts`.

<a id="42916cfc-0006"></a>

### Azure

- Pick a globally unique registry name -- ping `yourname.azurecr.io` to
  confirm it is free -- then replace `localhost` with `azure`.
- If `EXTERNAL-IP` on `nginx-ingress` never appears and events mention
  `Error syncing load balancer: failed to ensure load balancer:
  ensurePublicIPExists ...`, verify `azure-dns-label-name` in the Helm
  deployment matches the `frontendIP` label (the cluster name).
- If you run `workloads` again, Azure can remove the IP address.
  Lock the resource as shown in [this issue](https://stackoverflow.com/questions/66435282/how-to-make-azure-not-delete-public-ip-when-deleting-service-ingress-controlle).

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Last review: 2026.12.18

Back to [yuruna-project](../../README.md) - [Yuruna](https://yuruna.com)
