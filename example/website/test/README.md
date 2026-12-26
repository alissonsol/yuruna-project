<a id="website-test-cycles"></a>

# Website cycles

The website example has full installation and warm cycles for 2 Ubuntu releases.
All hosts that use `test/test.runner.yml` run the Windows 11 sequence first.
Then each host runs the Ubuntu Server 26.04 website test with SSH.
The runner saves a Kubernetes snapshot on each host.
If you select the page test for Ubuntu Server 26.04, it runs after a full installation with SSH.

## Select a sequence

Open `test/test.runner.yml` in the active project.
In `sequences:`, replace the Ubuntu entry with one of these names.

| Sequence | Result |
| --- | --- |
| `workload.guest.ubuntu.server.26.k8s.website.warm.ssh` | The default test uses SSH and a Kubernetes snapshot. |
| `workload.guest.ubuntu.server.26.k8s.website` | A new installation uses the graphical interface. |
| `workload.guest.ubuntu.server.26.k8s.website.page.ssh` | A new installation uses SSH. A browser opens the website. |

For an orchestration cycle, put only `website.ubuntu26.warm` or `website.ubuntu24.warm` in `sequences:`.
Do not mix an orchestration sequence with a direct guest sequence.

Start with a new VM for each release.
For each cycle, make sure that the website test shows `HTTP/1.1 200 OK`.

See [Website test sequences](read.more.md) for all sequences, snapshot limits, and browser tests.

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Last review: 2026.12.26

Back to [Website example](../README.md) - [yuruna-project](../../../README.md) - [Yuruna](https://yuruna.com)
