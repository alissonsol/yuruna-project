# Software inventories

[Inventory files and commands](README.md)

<a id="scope"></a>

## Inventory scope and limits

See [Yuruna SBOM maintenance](https://yuruna.link/427fb0be-0001) for the standards and procedures.
Each inventory has 3 formats.

- SPDX (ISO/IEC 5962:2021)
- CycloneDX (ECMA-424, second edition)
- SWID (2015 XML).

The repository inventory uses the .NET manifests, LibMan declarations for browser libraries, and base images in Dockerfiles.
The other inventories use the declarations in the scripts for setup and deployment.
The inventories do not show which software is on a machine.

The tool reads the local files. It does not use the network, restore packages, examine containers, or make lockfiles.
The project has no NuGet lockfiles in Git. Thus, the tool cannot identify all indirect dependencies.
The source inventory excludes local copies of LibMan files and operating system packages in containers.

A tag or a range of versions does not identify an exact version.
Each entry gives the source path and line number if available.
It can also give a checksum from the source and information about missing data.

## Previous files

If the tool replaces a file, it saves the previous file for comparison.
For a new file, there is no previous file.
If the contents stay the same, the tool keeps the file and its backup.

<a id="hook"></a>

## Git hook

To enable the hook in your clone, run this command one time.

```sh
git config core.hooksPath tools/githooks
```

The pre-commit hook reads the source files in the Git index.
It updates the inventories and adds the changed files and their `.previous` copies to the index.
The hook also updates translations.
The Git configuration applies only to the current clone.

To update the inventories from the Git index manually, run this command.

```sh
python3 tools/Sync-Sbom.py --update --staged --stage
```

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Last review: 2026.12.25

Back to [yuruna-project](../../README.md).
