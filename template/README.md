<a id="42ae9029-0001"></a>

<a id="yuruna-template-project"></a>

# Project template

Use this project template to start a new project. See
[architecture.md](https://github.com/alissonsol/yuruna/blob/main/docs/architecture.md) for
the three-phase model and CLI entry points, and the Connectivity
section of [Workarounds and FAQ](https://github.com/alissonsol/yuruna/blob/main/docs/workarounds.md)
before deploying.

<a id="42ae9029-0002"></a>

## Deploy

Search for `TO-SET` in `config/<cloud>/*.yml` and fill required values,
then from the framework's `automation/` folder (in your local clone of
[yuruna](https://github.com/alissonsol/yuruna), not this project repo):

```shell
Deploy-Resource.ps1  TO-SET localhost
Publish-Component.ps1 TO-SET localhost
Deploy-Workload.ps1  TO-SET localhost
```

<a id="42ae9029-0003"></a>

## Fill in

- **Resources** -- project resources description and OpenTofu outputs.
- **Components** -- project components description.
- **Workloads** -- project workloads description. The shipped
  `config/localhost/workloads.yml` is a minimal scaffold (namespace +
  image pull Secret + a `TO-SET` placeholder). For a full localhost
  pipeline with TLS (mkcert) and an nginx ingress, copy and adapt
  [example/website](../example/website/config/localhost/workloads.yml). Its
  [Azure configuration](../example/website/config/azure/workloads.yml)
  demonstrates cert-manager.
- **Validation** -- how to validate the system functionality.

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Last review: 2026.12.14

Back to [yuruna-project](../README.md) - [Yuruna](https://yuruna.com)
