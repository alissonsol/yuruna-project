# Project maintenance

[Project guide](README.md)

## PowerShell

The PowerShell analyzer uses the default rules of the framework.
It also uses the framework rule that reports a `catch` block that discards the error.
Run the analyzer from the root of the repository.
It reports all severity levels. When you synchronize the rules, keep the
script metadata for each repository.

Use ASCII for PowerShell files. The framework does not let you add a byte-order mark
(BOM). For Unicode files, a BOM is necessary for the analyzer.
To save your changes without a BOM, use `[System.Text.UTF8Encoding]::new($false)`.

## References

- See [Baseline, Configuration, Implementation, and Telemetry](https://yuruna.link/42fa6f45-0041) for the terms in the framework.
  Project declarations give the Configuration. The Implementation is the behavior of the software.
  The results that the software collects are Telemetry. A snapshot baseline keeps its usual meaning.
- [Framework architecture](https://github.com/alissonsol/yuruna/blob/main/docs/architecture.md)
- [Workarounds and FAQ](https://github.com/alissonsol/yuruna/blob/main/docs/workarounds.md) for connections and setup
- [CONTRIBUTING.md](https://github.com/alissonsol/yuruna/blob/main/.github/CONTRIBUTING.md)
- [SECURITY.md](https://github.com/alissonsol/yuruna/blob/main/.github/SECURITY.md)

## Git hooks and translation

The Git hook `tools/githooks/pre-commit` examines the source metadata of staged files.
It makes draft translations for new display text and updates the SBOMs.
To enable this hook in your clone, run `git config core.hooksPath tools/githooks` one time.
The framework installer enables only the hook in the framework checkout.

The Git hook `tools/githooks/commit-msg` refuses a commit message that contains
a credit for a tool. The same command enables this hook.

The hook looks for the framework checkout next to this repository or at
`YURUNA_FRAMEWORK_ROOT`. If the checkout is missing, the hook gives a warning
and lets the commit continue without the metadata check or translations.
If the metadata check finds errors, it prevents the commit. Translation errors
only cause warnings.

For new or changed display text, the translation tool makes a machine
translation for each supported locale in the framework manifest.
With `-fill`, `dev-only/New-Translation.ps1` also includes planned locales.

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Last review: 2026.12.26

Back to [Yuruna](https://yuruna.com)
