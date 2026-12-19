<a id="website-test-cycles"></a>

# Website cycles

The website example has full installation and warm cycles for 2 Ubuntu releases.
All hosts that use `test/test.runner.yml` run the Windows 11 sequence first.
Then each host runs the Ubuntu Server 26.04 website test with SSH.
The runner saves a Kubernetes snapshot on each host.
If you select the page test for Ubuntu Server 26.04, it runs after a full installation with SSH.

| Top-level sequence | Ubuntu | Behavior |
|---|---|---|
| `workload.guest.ubuntu.server.26.k8s.website.warm.ssh` | 26 | Warm cycle with SSH and a website test |
| `workload.guest.ubuntu.server.26.k8s.website` | 26 | Full installation with a GUI workload |
| `workload.guest.ubuntu.server.24.k8s.website` | 24 | Full installation with a GUI workload |
| `workload.guest.ubuntu.server.26.k8s.website.ssh` | 26 | Full installation with an SSH workload |
| `workload.guest.ubuntu.server.24.k8s.website.ssh` | 24 | Full installation with an SSH workload |
| `workload.guest.ubuntu.server.26.k8s.website.page.ssh` | 26 | Full installation over SSH, then a page check in a browser inside the guest |
| `website.ubuntu26.warm` | 26 | Restore or build Kubernetes, then deploy and test |
| `website.ubuntu24.warm` | 24 | Restore or build Kubernetes, then deploy and test |

To run a sequence in each cycle, add it to `sequences:` in the cycle plan of the active project.
If a pool uses a different list, set **Framework URL** and **Project URL** on the **Pools** page of pool-control.
The **Project URL** selects the repository with the cycle plan.

To run a full installation with the GUI in each cycle, change only the Ubuntu entry in `test/test.runner.yml`.
Replace `workload.guest.ubuntu.server.26.k8s.website.warm.ssh` with `workload.guest.ubuntu.server.26.k8s.website`.

For an orchestration cycle, put only `website.ubuntu26.warm` or `website.ubuntu24.warm` in `sequences:`.
The orchestration sequence uses the `InvokeTestSequence` action to start a guest sequence.
Do not put an orchestration sequence and a direct guest entry in the same cycle.

Start with a new VM for each release. The first run installs Ubuntu and Kubernetes.
It does a check of the node and saves only the disk state.
Each release has a Kubernetes baseline snapshot.

- Ubuntu Server 24.04 uses `ubuntu-server-24-04-kubernetes-baseline-snapshot`.
- Ubuntu Server 26.04 uses `ubuntu-server-26-04-kubernetes-baseline-snapshot`.

Subsequent warm cycles restore the applicable snapshot before deployment.
The VM and DHCP identity stay the same.
The baseline and full installation use different accounts to prevent changes to the password records for the other installation.

The sequences that save and restore the snapshot use the same `snapshotPolicy`.
The time limit starts when the runner saves the snapshot.
The limit is 2 hours for Ubuntu Server 26.04 and 24 hours for Ubuntu Server 24.04.
At or after the limit, the runner builds a new snapshot before deployment.
The time limit does not start again when the runner restores a snapshot.

For a limit of `N` hours, set `snapshotPolicy.maxAgeHours` to `N` in each of these Ubuntu Server 26.04 files.
The value of `N` must be more than 0.

- [The baseline sequence](workload.guest.ubuntu.server.26.k8s.website.baseline.ssh.yml) saves the snapshot.
- [The warm sequence](workload.guest.ubuntu.server.26.k8s.website.warm.ssh.yml) does a check of this limit before it restores the snapshot.

If the checkout revisions, source hashes, or guest identity change, the runner builds a new snapshot.
If the runner cannot verify the owner of the manifest, it stops without automatic deletion of the VM.

The source list identifies the inputs for each version. It does not give the digest of the ISO image.
The list includes the files that follow.

- Entry points on the host and shared builders for each hypervisor
- Tools for image downloads, cloud-init templates, and initial network settings
- Download tools for the guest, release wrappers, and shared Ubuntu installers
- Start sequences (`start.*`) and the baseline sequence

After a restore, the runner waits for SSH. It uses the Kubernetes administrator configuration
to update the client configuration. It sets the context name to `docker-desktop` for the website.
The runner waits for the Kubernetes API. Then it examines the nodes and the expiration dates of the certificates.
Each new build creates account credentials and cluster certificates.

For each cycle, make sure that the website test shows `HTTP/1.1 200 OK`.
When the runner restores a snapshot, it does not install Ubuntu or change the password again.

The browser test uses the full SSH installation as a prerequisite.
It installs a headless browser in the guest without a second deployment.
The test looks for the heading on the Privacy page.
It also opens Home with the **Yuruna website example** link.

The framework converts each [step sentence](https://yuruna.link/428e4df6-003c) (`step`) to a page action.
The heading and website name each identify one item at all window widths.
The page has 2 `Privacy` links. A small window hides the `Home` link.
For this test, the framework must support step sentences.
The default `sequences` list does not include the page test.

After login, the GUI workloads use the `shellInputPrime` snippet (`snippet`).
An echo command and a new OCR match prepare the console for the installation command.
See [console input](https://yuruna.link/42dc5bb9-0008) and the [snapshot contract](https://yuruna.link/428e4df6).

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Last review: 2026.12.18

Back to [Website example](../README.md) - [yuruna-project](../../../README.md) - [Yuruna](https://yuruna.com)
