# Build Loop with GitHub Actions

The workflow `.github/workflows/build-loop.yml` builds Loop on a GitHub-hosted Linux machine and gives you
`Loop.app.tar.gz` as a download. It runs `build-in-docker.sh`, the same script you would run on your own Linux computer.

> **License caveat. Read this first.** Apple's Xcode and iOS SDK license allows their use on Apple-branded
> computers. This workflow unpacks the iOS SDK from Xcode.xip and uses it on GitHub's Linux machines, which is
> outside those terms. This project does not give legal advice and does not decide this for you: read Apple's
> license and decide for yourself whether you may do this. Do not share the Xcode.xip or the SDK with others.

> **Not for dosing.** A simulator build is for development and testing only, not for real diabetes management.

## What the workflow does

1. Stops early with a clear message if the secret `XCODE_XIP_URL` is missing.
2. Frees disk space (removes Android SDK, .NET, GHC, CodeQL and unused Docker images) to get from about 14 GB to
   about 50 GB free, and prints `df` before and after.
3. Downloads Xcode.xip from your private URL, without printing the URL. If you set `XCODE_XIP_SHA256`, it checks the file.
4. Runs `build-in-docker.sh` with `BUILD_ONLY=1`, your `loop_ref` and `loop_repo`.
5. Uploads `Loop.app.tar.gz`, `build.log` and `revision.txt` as an artifact (also when the build fails, so you can
   read the log). Artifacts are kept for 14 days.

The job has a 4-hour timeout, only the `contents: read` permission, and one run at a time per branch (later runs wait).

## Set the secrets

Xcode.xip cannot be stored in the repository. You host it yourself at a private, pre-signed download URL
(for example a time-limited link from your own cloud storage) and give that URL to the workflow as a secret.

In your repository: **Settings > Secrets and variables > Actions > New repository secret**.

| Secret | Required | Value |
|---|---|---|
| `XCODE_XIP_URL` | yes | Private download URL of Xcode.xip. Make it valid for at least a few hours; a download that returns an error fails the run. |
| `XCODE_XIP_SHA256` | no | SHA-256 of Xcode.xip (`shasum -a 256 Xcode.xip`). If set, a different file fails the run. |

Secrets are hidden in logs, and the workflow never prints the URL. Anyone who can edit workflows in the repository can
still read them, so use a private repository or a limited-use URL.

## Start it

**Actions** tab > **Build Loop** > **Run workflow**. Choose:

- `loop_ref`: branch or tag of LoopWorkspace (default `dev`)
- `loop_repo`: LoopWorkspace git URL (default `https://github.com/LoopKit/LoopWorkspace.git`, so you can build a fork)

A weekly schedule is in the file but commented out. Remove the `#` characters to enable it. Scheduled runs need a
fresh Xcode.xip URL each time, so use a URL that stays valid.

## Get the app and run it on a Mac

1. Open the finished run and download the artifact `loop-build-<number>` at the bottom of the page.
2. Unzip it. It contains `Loop.app.tar.gz`, `build.log` and `revision.txt`.
3. On a Mac with Xcode, in a checkout of this repository:

   ```
   ./run-in-apple-simulator.sh path/to/Loop.app.tar.gz
   ```

   This installs the app on a freshly erased iPhone in Apple's Simulator.

## Time and cost

- Expect roughly 1 to 3 hours: about 10 to 20 minutes for cleanup and the download, the rest for setup and the build.
  The first run is not faster or slower than later ones (see Caching). This is an estimate; it has not been measured.
- Standard GitHub-hosted runners (`ubuntu-latest`) are free in public repositories. In private repositories the
  runs use your included minutes, then are billed.
- Larger runners are paid in every repository. You only need one if the standard runner runs out of disk or time.

## Caching: not used

The build downloads about 30 GB (toolchain, SDK parts, dependencies). GitHub's cache holds at most 10 GB per
repository and removes old entries, so the download would not fit, and saving and restoring tens of gigabytes would take about
as long as downloading it again. A wrong or stale cache could also break the build quietly. So every run starts clean.

## If it fails

- Read `build.log` in the artifact first.
- "No space left on device": the runner is too small; use a larger runner.
- Download error: the Xcode URL has expired or is wrong; make a new one and update the secret.
- More hints: [TROUBLESHOOTING.md](TROUBLESHOOTING.md).
