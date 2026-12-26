# Tool behavior

[Project commands](README.md)

## Software inventories

`Sync-Sbom.py` maintains the repository, host, and guest software inventories.
See [SBOM maintenance](../docs/sbom/README.md) for the formats, comparison files,
and local pre-commit setup. It uses existing declarations and locks without
restoring dependencies.

## Ubuntu workloads

The `example-workload.sh` script prepares the registry and limits cache cleanup for
the website and Text-to-SQL workloads on Ubuntu. Each example uses `Publish-Component`
to build and push images. Other entry points can use the functions in this script.

Each entry point loads the script from the project checkout and gives the example and component names.
The entry point controls deployment and readiness tests.
Keep this script in copies of the project archive.

If registry setup, a pull, a build, or a push fails, `example_fail <class> <message>` stops the script before deployment.
It writes one `YURUNA_RESULT` line and returns exit code 1.
The SSH actions read the failure class in `canonical_failure_class`.
The `error_message` field gives the cause. For example, an upstream registry can limit image pulls
and return `toomanyrequests`.

Each workload sets `YURUNA_EXAMPLE_SELF_SIGNED_CERT=1` before publication.
Deployment gives the pod a temporary certificate.
The guest can run without a development certificate or password file.
The container image contains no certificate or password file.

## Local registry

The client and the node use the same guest. The local registry opens port 5000 only on `127.0.0.1`.
An open port on the LAN lets each machine on that network push images.
The script replaces a registry container that listens on all addresses or uses a different image.
It keeps the data volume at `/var/lib/registry`.
Before a registry update, make a backup of the volume.

The `REGISTRY_TAG` variable gives the exact release for `registry:3.1.5`.
The `REGISTRY_DIGEST` variable gives the SHA-256 digest of the image index.
The script compares the digest before it replaces the container.
The caching proxy of the framework keeps this tag in the cache.
For a new release, change the tag in the list for the proxy.
Then rebuild the proxy to put the new release in the cache.

## Build tests

The `Invoke-ExampleBuildTest.ps1` script compares the copies of the PowerShell module.
It examines the certificate Secret, the new password, and the exit codes of the wrapper.
No argument or output can contain the password. This also applies if kubectl returns the Secret.
The examples must contain no private keys or literal certificate passwords.
If Helm and powershell-yaml are available, the test also examines the output of the charts.

The time limit for `Invoke-BoundedDocker -docker_command_timeout_seconds` includes execution and the output drain.
The wrapper gives Docker the exact arguments and reads the 2 output streams at the same time.
The time limit includes time to stop the process tree.
If the wrapper cannot read all the output, the operation fails.

The launcher tests use a substitute for Docker.
Each launcher gives Docker the name of the environment variable for the certificate password.
If the variable has no value, the launcher reads the adjacent password file for this run.
On Windows, the batch launcher must continue after the substitute `.cmd` file returns.
The tests restore the fixture environment before they return to the shell.

The PowerShell and Bash functions read base images from each `FROM ${REGISTRY}<image>` line in the component Dockerfile.
The `ARG REGISTRY=<upstream>/` line gives the default registry.
If a base image has this prefix, a default registry is necessary.
A local image can have a different registry prefix. The repository and tag must be the same.
For example, `base:RC` and `base:rc` can identify different builds.

Without a prefixed image, the PowerShell function has no images to prepare.
The Bash function stops before the build if it cannot find a prefixed image.

The functions look for the cache in `http_proxy` and then in `/etc/yuruna/host.env`.
The last test waits a maximum of 10 seconds for `yuruna-caching-proxy-service:5000`.
If the base image is missing from the registry and local Docker store, the functions do one search for each run.
If the cache pull fails, the function tries MCR with a time limit.
The tests examine this sequence and the operation without a cache. They run offline.

## Application tests

The schema service keeps a name index for each catalog. It keeps the sequence of foreign keys.
To test the index, run `dotnet run --project example/text-to-sql/tests/ServiceContracts.Tests -- --schema-index`.
Each agent run uses `Complete` to record the result and duration.

Run `python3 tools/test_example_consistency.py` to compare deployment phases, build wrappers, local resources, and sequences for Ubuntu.
The localhost examples use the same infrastructure variables and deployment steps.
Only Text-to-SQL has a step for the database Secret.

Before installation, the deployment compares the SHA-256 hash of the downloaded ingress chart with the hash from the repository index.
See `ingress_chart_version` and `ingress_chart_sha256` for the release and hash.
The examples use F5 NGINX Ingress Controller.
The `ingress_image_digest` variable gives the SHA-256 digest of the image index.
Helm removes the previous release in `ingress-ns` before installation.
The other releases in this namespace stay in place.

The fixture for the guest account tests sudo selection, literal home paths, and failures to find an account.
It runs without a deployment. On Windows, the tests compare the sources without the POSIX command fixture.
Use the same named regions for shared operations.
For each release, keep the metadata and configuration in the files for that release.
See [source consistency](https://yuruna.link/42e220c4-0009).

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Last review: 2026.12.26

Back to [yuruna-project](../README.md) - [Yuruna](https://yuruna.com)
