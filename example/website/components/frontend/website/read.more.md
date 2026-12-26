# Website reference

[Front end guide](README.md)

<a id="certificate"></a>

## Development certificate

A software container runs the website with Kestrel.
The container image contains the application and its dependencies without a certificate or password.
Kestrel reads the PFX file from a mount and the password from an environment variable.
The repository, image layers, and deployment manifests contain no key or password.

The example looks for the PFX password in this sequence.

1. If `ASPNETCORE_Kestrel__Certificates__Default__Password` has a value, the example uses it.
   A different password in the file has no effect.
2. If the variable has no value, the example reads `~/.aspnet/https/aspnetapp.pfx.password` next to the PFX.
   The password file contains one line of plain text.
   The example ignores CR and LF characters at the end of the file.
   If the file is then empty, the example ignores it.

If the 2 sources have no value, the example opens the PFX without a password.
This is possible only for a PFX that has no password.

On Ubuntu and Windows guests, the `k8s` scripts export `aspnetapp.pfx` with a random password.
The operating system supplies 32 random bytes. The script saves the 64 hexadecimal characters in `aspnetapp.pfx.password`.
Only the owner can read the file. Ubuntu uses mode `600`. Windows limits the ACL to the current user.

The command line and output do not show the password.
The scripts have no fixed password.
If a guest PFX has no password file, run the `k8s` workload again to replace the PFX.

On your machine, use these commands to make the certificate with a random password.

```powershell
dotnet dev-certs https --check --trust              # check
mkdir $HOME/.aspnet/https
$env:ASPNETCORE_Kestrel__Certificates__Default__Password = [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(16))
dotnet dev-certs https -ep $HOME/.aspnet/https/aspnetapp.pfx -p $env:ASPNETCORE_Kestrel__Certificates__Default__Password
dotnet dev-certs https --trust
```

If the certificate is already available, keep it for other applications.
The command `dotnet dev-certs https --clean` removes all development certificates.

In each shell for a build, deployment, or local run, keep the password in the variable.

To use a file instead, first restrict access to the folder to your account.
The file contains the password in plain text.
`Set-Content` does not restrict access to the file.
If other users can read the file, keep the password in the variable only.

```powershell
Set-Content -LiteralPath $HOME/.aspnet/https/aspnetapp.pfx.password -Value $env:ASPNETCORE_Kestrel__Certificates__Default__Password
```

Only with `-p` does `dotnet dev-certs` write the private key.
A public certificate without that key cannot supply HTTPS.
You can also use a PFX from a different tool.
For a PFX without a password, the variable and the password file can be empty or missing.

<a id="mounts"></a>

### Where the certificate goes

| Run | Certificate | Password |
| --- | --- | --- |
| `Start-WebsiteFrontendContainer.ps1`, `docker-run-dev.cmd` | Read-only mount of `~/.aspnet/https` at `/https` | Docker gets the variable name. If the variable has no value, the script reads `aspnetapp.pfx.password`. |
| Cluster, `Deploy-Workload.ps1` | Kubernetes Secret `website-pod-cert`, mounted at `/https` | random per deployment, read through `secretKeyRef` |
| Automation with no developer certificate (`YURUNA_EXAMPLE_SELF_SIGNED_CERT=1`) | the same Secret, holding a temporary self-signed certificate | the same |

Each `config/<cloud>/workloads.yml` runs
[Set-TlsCertificateSecret.ps1](Set-TlsCertificateSecret.ps1) immediately before installation of the chart.
The `helm upgrade --install --atomic` command waits for the pod.
The pod cannot start without its Secret.

The script opens the PFX with the password from the environment or the adjacent file.
For automatic deployment, it can also issue a temporary certificate.
The script creates a password of 256 random bits in memory.
It exports the certificate with this password and sends the Secret to `kubectl create` on standard input.

- The script keeps the new password out of workload variables, files, and command arguments.
  The deployment engine copies variables to `values.yaml`, the environment, and debug logs.
  It also shows failed commands. A process list can show the arguments.
- The `create` operation keeps the Secret data out of the `last-applied-configuration` annotation.
- Each deployment deletes its namespace and creates it again. The Secret and password last one deployment.
  Only the script uses your initial password to open your file. The cluster does not receive that password.
- The pod mounts only `aspnetapp.pfx` with mode `0440`. It gets the password from an environment variable.
  The application runs as root and can read the file.
  The setting `fsGroup: 1654` also gives read access to the non-root user of the .NET base image.
- The `.dockerignore` file keeps `*.pfx`, `*.p12`, `*.pem`, and `*.key` out of all build stages.

The `Assert-DevelopmentTlsCertificate.ps1` script opens the certificate and looks for its private key.
If the certificate is missing or the password is unknown, automation can set `YURUNA_EXAMPLE_SELF_SIGNED_CERT=1`.
The Ubuntu workloads use this setting. The temporary certificate expires after 30 days.

<a id="tests"></a>

### Test the image and the deployment

The image must contain no key or password.
After [publication](../../../README.md#42916cfc-0002), run these commands in Bash.

```bash
image=localhost:5000/website/website:latest
# The next command must give no output.
docker history --no-trunc --format '{{.CreatedBy}}' "$image" | grep -i -E 'pfx|p12|\.pem|\.key'
# The application folder: expect no .pfx, .p12, .pem, or .key file.
docker run --rm --entrypoint ls "$image" -la /app
# The next command excludes the CA certificates. It must give no output.
docker run --rm --entrypoint sh "$image" -c "find / -xdev -type f \( -name '*.pfx' -o -name '*.p12' -o -name '*.key' -o -name '*.pem' \) -not -path '/etc/ssl/*' -not -path '/usr/share/ca-certificates/*' 2>/dev/null"
# Make sure that the output contains no ASPNETCORE_Kestrel password.
docker image inspect --format '{{json .Config.Env}}' "$image"
```

Make sure that the website uses the certificate from the Secret.

```bash
kubectl wait --for=condition=available deployment/website -n website --timeout=240s
kubectl describe secret website-pod-cert -n website  # aspnetapp.pfx, password
kubectl get deployment website -n website -o jsonpath='{.spec.template.spec.containers[0].env}'   # secretKeyRef, no literal value
kubectl exec -n website deploy/website -- ls -lL /https                  # only aspnetapp.pfx, mode -r--r-----
kubectl port-forward -n website svc/website 8443:443 &
curl -ksS -o /dev/null -w '%{http_code}\n' https://localhost:8443/       # 200
echo | openssl s_client -connect localhost:8443 2>/dev/null | openssl x509 -noout -subject -dates
curl -ksS -o /dev/null -w '%{http_code}\n' http://localhost/             # HTTP 200 through the ingress (test-localhost.sh)
```

The readiness probe sends an HTTPS request to port 443.
The probe gives a satisfactory result only if Kestrel opens the PFX with the password from the Secret.
The website and Text-to-SQL Helm deployments and the standalone website pod use the same probe.
It starts after 5 seconds and runs at intervals of 5 seconds. The limit is 12 failures.

The TCP liveness probe starts after 60 seconds.
If the process does not accept connections, 6 failures at intervals of 10 seconds cause a restart.
This probe sends no requests to the database or an external model service.

The standalone pod uses the same CPU, memory, and temporary storage limits as the website deployment.
Text-to-SQL has a different memory limit.
The 2 ingresses disable redirection from HTTP to HTTPS.
The HTTP test gets status 200 directly. Traffic to the application uses HTTPS.

<a id="visual-studio"></a>

## Make or change the website project

1. In `components/frontend`, run `dotnet new webapp -o website`.
   See [Get started with ASP.NET Core](https://learn.microsoft.com/en-us/aspnet/core/getting-started/?view=aspnetcore-10.0).
2. Add `**/wwwroot/lib/*` to `.gitignore`.
3. Open the `website` directory.
4. If the project does not have `Microsoft.VisualStudio.Azure.Containers.Tools.Targets`, run this command.

   ```sh
   dotnet add package Microsoft.VisualStudio.Azure.Containers.Tools.Targets --version 1.23.0
   ```

5. In [Visual Studio](https://learn.microsoft.com/en-us/aspnet/core/host-and-deploy/docker/visual-studio-tools-for-docker?view=aspnetcore-10.0), right-click the project.
6. Select `Add -> Docker Support...`.
   See [Running pre-built container images with HTTPS](https://learn.microsoft.com/en-us/aspnet/core/security/docker-https?view=aspnetcore-10.0).
7. Test the project with IIS Express.
8. Test the project with Docker.

The Linux build and the Visual Studio debugger use `Dockerfile`.
If Docker Desktop shows "Volume sharing is not enabled", open **Settings > Resources > File Sharing**.
Add the necessary directories. Select **Apply & Restart**.

<a id="running-the-docker-image-locally"></a>

## Run the Docker image locally

<a id="docker-options"></a>

### Docker

- To run `website:dev` with the name `website`, start the Docker build in the Visual Studio debugger.
  If the container continues to run after the debugger stops, stop the container.
- Or run [Start-WebsiteFrontendContainer.ps1](Start-WebsiteFrontendContainer.ps1).
  It builds `yrn42website-prefix/website:latest` and runs the container as `yrn42website-prefix-example-website`.
  The script mounts `~/.aspnet/https` for read access only.
  If it cannot open the certificate, it stops before the build.
  The [docker-run-dev.cmd](docker-run-dev.cmd) script does the same operations without this initial check.
  Open `http://localhost:8000/` or `https://localhost:8001/`.

  If `ASPNETCORE_Kestrel__Certificates__Default__Password` has no value, each launcher reads `~/.aspnet/https/aspnetapp.pfx.password` for this run.
  Docker gets the variable name. The launcher does not show the password.
  Each launcher starts the build in the directory of the launcher. If the build fails, the launcher stops.
  If the container fails, the launcher returns an error to the shell.

- Or [publish the image](../../../README.md#42916cfc-0002).
  Then run the container interactively.
  The command gives Docker only the name of the password variable.
  ```
  docker run --rm -it -p 8000:80 -p 8001:443 --name "test-website" \
    -e ASPNETCORE_URLS="https://+;http://+" -e ASPNETCORE_HTTPS_PORT=8001 \
    -e ASPNETCORE_Kestrel__Certificates__Default__Password \
    -e ASPNETCORE_Kestrel__Certificates__Default__Path=/https/aspnetapp.pfx \
    -v "$HOME/.aspnet/https:/https:ro" \
    localhost:5000/website/website:latest
  ```

<a id="pod"></a>

### Kubernetes (docker-desktop cluster)

```bash
# See ../../../README.md
pwsh ./Set-TlsCertificateSecret.ps1 -namespace default -secret_name website-pod-cert
kubectl apply -n default -f website-pod.yaml
kubectl apply -n default -f website-service.yaml
kubectl port-forward services/website-service 8000:80 8001:443 -n default
```

Open <http://localhost:8000/>. After the test, press Ctrl+C.
To remove the test resources, run these commands.

```bash
kubectl delete -n default svc website-service
kubectl delete -n default pod website-pod
kubectl delete -n default secret website-pod-cert
```

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Last review: 2026.12.26

Back to [Website example](../../../README.md) - [yuruna-project](../../../../../README.md) - [Yuruna](https://yuruna.com)
