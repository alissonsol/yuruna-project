<a id="4225cd3d-0001"></a>

<a id="software-bill-of-materials"></a>

# SBOM

The inventories list the project applications, their dependencies, and the software for hosts and guests.

| Scope | SPDX 2.2.1 JSON | CycloneDX 1.7 JSON | SWID 2015 XML |
|---|---|---|---|
| Repository | [repository.spdx.json](repository.spdx.json) | [repository.cdx.json](repository.cdx.json) | [repository.swidtag](repository.swidtag) |
| Hosts | [hosts.spdx.json](hosts.spdx.json) | [hosts.cdx.json](hosts.cdx.json) | [hosts.swidtag](hosts.swidtag) |
| Guests | [guests.spdx.json](guests.spdx.json) | [guests.cdx.json](guests.cdx.json) | [guests.swidtag](guests.swidtag) |

<a id="4225cd3d-0002"></a>

## What the inventory establishes

See [Inventory scope and limits](read.more.md#scope).

<a id="4225cd3d-0003"></a>

## Update and compare

From the repository root, use Git and Python 3.11 or later.

```sh
python3 tools/Sync-Sbom.py --update
python3 tools/Sync-Sbom.py --check
git diff --no-index docs/sbom/repository.spdx.json.previous docs/sbom/repository.spdx.json
```

If necessary, use `python` in place of `python3`.
For each change, the tool keeps the previous file with the suffix `.previous`.

<a id="4225cd3d-0004"></a>

## Before a commit

See [Git hook configuration](read.more.md#hook).

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Last review: 2026.11.08

Back to [yuruna-project](../../README.md).
