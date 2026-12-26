<a id="42f64340-0001"></a>

<a id="frontendwebsite"></a>

# Website front end

The website front end renders the Home and Privacy pages of the Yuruna website example.
Open PowerShell in `example/website/components/frontend/website`.

<a id="42f64340-0002"></a>

## Client-side libraries (LibMan)

Git ignores `wwwroot/lib/*`. The build restores the libraries from `libman.json`.
The Dockerfile installs `Microsoft.Web.LibraryManager.Cli` and runs `libman restore` before `dotnet publish --no-restore`.
For a local `dotnet run` without Docker, run these commands one time.

```powershell
dotnet tool install -g Microsoft.Web.LibraryManager.Cli
libman restore
```
To run the website without a container, use `dotnet run`.

<a id="42f64340-0003"></a>

## Development certificate

For HTTPS, prepare the [certificate and password](read.more.md#certificate).

<a id="42f64340-0004"></a>

### Where the certificate goes

[Mounts and Kubernetes Secrets](read.more.md#mounts)

<a id="42f64340-0005"></a>

### Checking an image and a deployment

[Image, HTTPS, and probe tests](read.more.md#tests)

<a id="42f64340-0006"></a>

## Regenerating and modifying the website project

[Visual Studio procedure](read.more.md#visual-studio)

<a id="42f64340-0007"></a>

## Running the docker image locally

Use Docker or Kubernetes.

<a id="42f64340-0008"></a>

### Docker

Run `pwsh ./Start-WebsiteFrontendContainer.ps1`.
Open <http://localhost:8000/> or <https://localhost:8001/>.
See [Other Docker options](read.more.md#docker-options).

<a id="42f64340-0009"></a>

### Kubernetes (docker-desktop cluster)

[Publish the image](../../../README.md#42916cfc-0002). Then [start the pod and service](read.more.md#pod).

---

LICENSEURI https://yuruna.link/license

Copyright (c) 2019-2026 by Alisson Sol et al.

Last review: 2026.12.26

Back to [Website example](../../../README.md) - [yuruna-project](../../../../../README.md) - [Yuruna](https://yuruna.com)
