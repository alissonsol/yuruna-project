<a id="42b9e3dc-0001"></a>

# Yuruna Examples

**NOTE**: Because some examples share the same ingress component and
namespace, deploying one can supersede another. To restore the
previously working example, redeploy its ingress rules. See the
Connectivity section of the
[Workarounds and FAQ](https://github.com/alissonsol/yuruna/blob/main/docs/workarounds.md).

<a id="42b9e3dc-0002"></a>

## Basic end-to-end test

- [Yuruna website example](website/README.md): A simple .NET C# website container deployed to a Kubernetes cluster.

<a id="42b9e3dc-0003"></a>

## Early-stage examples

- [Yuruna Text-to-SQL](text-to-sql/README.md) -- **Early release.** Read-only
  text-to-SQL web app on ASP.NET Core + PostgreSQL. Runs locally
  and deploys through the full Yuruna three-phase model
  (`Deploy-Resource` / `Publish-Component` / `Deploy-Workload`); Claude
  activates when `ANTHROPIC_API_KEY` is set.

<a id="42b9e3dc-0004"></a>

## Template

- The [project template](../template/) for creating a new project: copy it
  to a new folder, then make needed changes and add component code
  (search for `TO-SET`).

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Last review: 2026.12.14

Back to [yuruna-project](../README.md) - [Yuruna](https://yuruna.com)
