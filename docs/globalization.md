<a id="42a0328b-0001"></a>

<a id="project-display-text"></a>

# Display text

The [language guide](https://github.com/alissonsol/yuruna/blob/main/docs/globalization.md)
gives information about locale selection, catalog messages, supported languages, and the translation exchange.
English is the source language for project display text.
Some [documents for operators](pt-BR/index.md) are available in Portuguese.
The locale manifest of the framework gives the languages for the software.

Do not change project IDs, paths, commands, image names, or protocol fields.
Use the project locale map and its file of source hashes to translate only the selected display text.
Do not change YAML keys to translate a description.
For each field, the framework exports the source text and a pointer.
After validation, the import writes the translation to the field that the pointer identifies.

After a change to the English text, the framework writes a machine translation to the locale map.
It adds `"origin": "machine"` to the applicable row in the file of source hashes.
When the maintainers import a professional translation, the framework replaces the draft and removes the marker.
The hash identifies the English source for the translation.

From the framework, run `framework/tools/Invoke-ProjectLocaleMap.ps1 -project_root` with the absolute path to this checkout.
Then run the full check of the 2 repositories.

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Last review: 2026.12.26

Back to [yuruna-project](../README.md) - [Yuruna](https://yuruna.com)
