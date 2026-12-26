<a id="42ae9029-0001"></a>

<a id="yuruna-template-project"></a>

# Project template

Use this template to start a project.
See [architecture.md](https://github.com/alissonsol/yuruna/blob/main/docs/architecture.md)
for the 3 phases and the commands for each phase.
Before deployment, read the Connectivity section in
[Workarounds and FAQ](https://github.com/alissonsol/yuruna/blob/main/docs/workarounds.md).

<a id="42ae9029-0002"></a>

## Deploy

1. Find `TO-SET` in `config/<cloud>/*.yml`.
2. Replace each placeholder with the necessary value.
3. Go to the `framework/automation/` directory in your [Yuruna framework](https://github.com/alissonsol/yuruna) clone.
4. In each command, replace `TO-SET` with the path to the project root.
5. Run the commands in the sequence that follows.

```shell
./Deploy-Resource.ps1  TO-SET localhost
./Publish-Component.ps1 TO-SET localhost
./Deploy-Workload.ps1  TO-SET localhost
```

<a id="42ae9029-0003"></a>

## Fill in

- **Resources**. List the resources and the OpenTofu outputs.
- **Components**. List each component of the project.
- **Workloads**. List the workloads in `config/localhost/workloads.yml`.
  The template includes a namespace, a Secret for access to the registry, and a `TO-SET` placeholder.
  For TLS with mkcert and F5 NGINX Ingress Controller on localhost, copy the
  [website example](../example/website/config/localhost/workloads.yml).
  Change the copy for your project.
  The [Azure configuration](../example/website/config/azure/workloads.yml) shows how to use cert-manager.
- **Validation**. List the tests that show that the system operates correctly.

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Last review: 2026.12.26

Back to [yuruna-project](../README.md) - [Yuruna](https://yuruna.com)
