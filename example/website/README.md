<a id="42916cfc-0001"></a>

# Yuruna website example

A software container runs the .NET website in Kubernetes.
The container image contains the C# application and its dependencies.

<a id="42916cfc-0002"></a>

## Deploy

[Libraries and certificates](components/frontend/website/README.md)

1. Find `TO-SET` in `config/<cloud>/*.yml`.
2. Use the [Cloud](read.more.md#cloud) section to set the necessary values.
3. Read the Connectivity section in [Workarounds and FAQ](https://github.com/alissonsol/yuruna/blob/main/docs/workarounds.md).
4. In `pwsh`, set `$website` to the full path of the `example/website/` directory.
5. Go to `framework/automation/` in the Yuruna checkout.
6. Run the commands in the sequence that follows.

```powershell
./Deploy-Resource.ps1  $website localhost
./Publish-Component.ps1 $website localhost
./Deploy-Workload.ps1  $website localhost
```

<a id="42916cfc-0003"></a>

## What this project contains

[Resources, components, and workloads](read.more.md#project)

<a id="42916cfc-0004"></a>

## Validation

- Open the endpoint printed after publishing workloads.
- `kubectl get services --all-namespaces`
- `kubectl get events --all-namespaces`

<a id="42916cfc-0005"></a>

## Cloud

[AWS and Azure configuration](read.more.md#cloud)

<a id="42916cfc-0006"></a>

### Azure

[AKS requirements and certificates](read.more.md#azure)

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Last review: 2026.12.26

Back to [yuruna-project](../../README.md) - [Yuruna](https://yuruna.com)
