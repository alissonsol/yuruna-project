# Project tools

Run these commands from the repository root.

| Task | Command |
| --- | --- |
| Compare the copies of `Example.Build.psm1` | `pwsh tools/Sync-ExampleBuildModule.ps1 -check` |
| Copy the source module to both examples | `pwsh tools/Sync-ExampleBuildModule.ps1` |
| Test the build scripts | `pwsh tools/Invoke-ExampleBuildTest.ps1` |
| Compare the deployments and guest sequences | `python3 tools/test_example_consistency.py` |
| Examine the software inventories | `python3 tools/Sync-Sbom.py --check` |

The Ubuntu workloads load `example-workload.sh` from the project checkout.
Keep this file in each copy of the project.

See [Tool behavior](read.more.md) for registry settings, certificates, and tests.
See [SBOM maintenance](../docs/sbom/README.md) for inventory updates.

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Last review: 2026.12.26

Back to [yuruna-project](../README.md) - [Yuruna](https://yuruna.com)
