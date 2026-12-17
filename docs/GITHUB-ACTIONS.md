# Build Loop with GitHub Actions

The workflow `.github/workflows/build-loop.yml` builds Loop on a GitHub-hosted Linux machine and gives you
`Loop.app.tar.gz` as a download. It runs `build-in-docker.sh`, the same script you would run on your own Linux computer.

It needs Xcode.xip, for the iOS SDK, from one of two places:

- **GitHub's cache**, filled once by the separate workflow **Get Xcode (one-off)**, which downloads Xcode.xip from
  Apple with your Apple ID (see [Get Xcode with your Apple ID](#get-xcode-with-your-apple-id-one-off)); or
- **your own private download URL**, in the secret `XCODE_XIP_URL` (see [Or: your own URL](#or-your-own-url)).

Build Loop itself never uses Apple ID secrets and never signs in to Apple.

> **License caveat. Read this first.** Apple's Xcode and iOS SDK license (the
> [Xcode and Apple SDKs Agreement](https://www.apple.com/legal/sla/docs/xcode.pdf)) allows their use on Apple-branded
> computers. These workflows download Xcode.xip and use the iOS SDK on GitHub's Linux machines, which is outside those
> terms. This project does not give legal advice and does not decide this for you: read Apple's license and decide for
> yourself whether you may do this. Do not share the Xcode.xip or the SDK with others.

> **Not for dosing.** A simulator build is for development and testing only, not for real diabetes management.
> Signed builds for a real iPhone are an opt-in with their own warning: [Signed builds for a real iPhone](#signed-builds-for-a-real-iphone).

## What Build Loop does

1. Restores Xcode.xip from the cache (key `xcode-xip-<xcode_version>`). With no cache entry it uses `XCODE_XIP_URL`.
   If neither is there, it stops at once with a message to run **Get Xcode (one-off)** first.
2. Frees disk space (removes Android SDK, .NET, GHC, CodeQL and unused Docker images) to get from about 14 GB to
   about 50 GB free, and prints `df` before and after.
3. Only without a cache entry: downloads Xcode.xip from your private URL, without printing the URL. If you set
   `XCODE_XIP_SHA256`, it checks the file.
4. Runs `build-in-docker.sh` with `BUILD_ONLY=1`, your `branch` and `loop_workspace`.
5. Uploads `Loop.app.tar.gz`, `build.log` and `revision.txt` as an artifact (also when the build fails, so you can
   read the log). Artifacts are kept for 14 days.

A device build adds a check of the opt-in at the start, decodes the signing secrets before the build, deletes them
after it, and uploads `Loop.ipa` instead of `Loop.app.tar.gz` ([details](#signed-builds-for-a-real-iphone)).

The job has a 4-hour timeout, only the `contents: read` permission, and one run at a time per branch (later runs wait).

## Get Xcode with your Apple ID (one-off)

The workflow `.github/workflows/get-xcode.yml` (**Get Xcode (one-off)**) runs only when you start it. It signs in to
Apple with x86Sim's own sign-in (`get-xcode.sh --docker`, as on your own computer), downloads Xcode.xip and saves it
in this repository's GitHub Actions cache. If the cache already has that version, it does nothing.

1. **Set two secrets** (**Settings > Secrets and variables > Actions > New repository secret**):

   | Secret | Value |
   |---|---|
   | `APPLE_ID` | your Apple ID's email address. A free Apple ID is enough; use a separate one just for this if you prefer |
   | `APPLE_ID_PASSWORD` | its password |

   A new Apple ID may first need to accept the Apple Developer Agreement once at <https://developer.apple.com/account>.
2. **Make a verification code** just before you start, on a device signed in with that Apple ID:
   - iPhone or iPad: **Settings > your name > Sign-In & Security > Two-Factor Authentication > Get Verification Code**
   - Mac: **System Settings > your name > Sign-In & Security > Two-Factor Authentication > Get Verification Code**

   A code works once and for a few minutes, so start the workflow right away.
3. **Actions** tab > **Get Xcode (one-off)** > **Run workflow**, on the default branch. Fill in:
   - `xcode_version`: default `27.0` (matches the default iOS runtime). If Apple lists the release without the `.0`,
     use `27`, and use the same value in Build Loop.
   - `two_factor_code`: the code from step 2. The workflow masks it in the log as its first step.
   - `accept_apple_terms`: tick it only if you have read Apple's agreement and accept it (see the caveat above).
     Without it the workflow stops and downloads nothing.
4. When it is done, run **Build Loop** with the same `xcode_version`.

The cache key is `xcode-xip-<xcode_version>`, for example `xcode-xip-27.0`; the cached path is `~/xcode` on the runner.
You can see and delete the entry under **Actions > Caches**.

**Where things are kept.** Xcode.xip only in the cache entry. Apple's sign-in session lives in the container on the
runner and is removed with it; the password is never written anywhere but a temporary 0600 file that is deleted. The
secrets stay in GitHub until you delete them (**Settings > Secrets and variables > Actions**). Anyone who can edit
workflows in the repository can read secrets, so use a private repository, or a separate Apple ID.

**When the cache entry is gone.** GitHub removes cache entries that have not been used for 7 days, and the oldest
ones when the repository's caches pass 10 GB (Xcode.xip is several GB). Each Build Loop run uses the entry, so regular
builds keep it. When Build Loop says it has no Xcode, make a new code and run **Get Xcode (one-off)** again.
Caches are per branch, and entries made on the default branch are seen by all branches: run Get Xcode on the default
branch.

## Or: your own URL

Instead of the cache, you can host Xcode.xip yourself at a private, pre-signed download URL (for example a
time-limited link from your own cloud storage) and give that URL to Build Loop as a secret. It is used only when the
cache has no entry for `xcode_version`.

| Secret | Required | Value |
|---|---|---|
| `XCODE_XIP_URL` | without a cache entry | Private download URL of Xcode.xip. Make it valid for at least a few hours; a download that returns an error fails the run. |
| `XCODE_XIP_SHA256` | no | SHA-256 of Xcode.xip (`shasum -a 256 Xcode.xip`). If set, a different file fails the run. |

Secrets are hidden in logs, and the workflow never prints the URL. Anyone who can edit workflows in the repository can
still read them, so use a private repository or a limited-use URL.

## Choose the Loop workspace and branch once (optional)

To build your own fork or branch without typing it at every run (and for scheduled runs), set **repository
variables** (not secrets) under **Settings > Secrets and variables > Actions > Variables**:

| Variable | Example | Default when unset |
|---|---|---|
| `LOOP_WORKSPACE` | `https://github.com/your-name/LoopWorkspace.git` | `https://github.com/LoopKit/LoopWorkspace.git` |
| `LOOP_BRANCH` | `main` | `dev` |

A value typed when starting a run wins over the variable.

## Start it

**Actions** tab > **Build Loop** > **Run workflow**. Choose:

- `branch`: branch or tag of LoopWorkspace (empty: the `LOOP_BRANCH` variable, else `dev`)
- `loop_workspace`: LoopWorkspace git URL, to build a fork (empty: the `LOOP_WORKSPACE` variable, else
  `https://github.com/LoopKit/LoopWorkspace.git`)
- `xcode_version`: the Xcode version in the cache (default `27.0`)
- `build_target`: `simulator` (default) or `device`, and `device_build_ack` for a device build (see
  [Signed builds for a real iPhone](#signed-builds-for-a-real-iphone))

A weekly schedule is in the file but commented out. Remove the `#` characters to enable it. A weekly build also keeps
the cached Xcode.xip from expiring; with a URL instead, use one that stays valid.

## Get the app and run it on a Mac

1. Open the finished run and download the artifact `loop-build-<number>` at the bottom of the page.
2. Unzip it. It contains `Loop.app.tar.gz`, `build.log` and `revision.txt`.
3. On a Mac with Xcode, in a checkout of this repository:

   ```
   ./run-in-apple-simulator.sh path/to/Loop.app.tar.gz
   ```

   This installs the app on a freshly erased iPhone in Apple's Simulator.

## Signed builds for a real iPhone

With `build_target` set to `device`, Build Loop makes a signed `Loop.ipa` for real iPhones with your certificate and
provisioning profiles (README, [Signed builds for a real iPhone](../README.md#signed-builds-for-a-real-iphone): what
you need, which profiles, what is checked).

> **Read this first.** Loop is an automated insulin dosing app. This build uses a toolchain that neither Apple nor
> LoopKit has validated: swift.org's Swift compiler with x86Sim's changes, and Linux stand-ins for Xcode's tools. A
> wrong build can dose wrongly. Test it thoroughly before you rely on it. This is not medical advice. The run stops
> unless you tick `device_build_ack`, and it repeats this warning in the log.

> **Use a private repository.** Anyone with read access to a repository can download its workflow artifacts. In a
> public repository that is everyone, so your signed `Loop.ipa` (with your team ID and profiles embedded) would be
> public. The workflow warns when the repository is public. Anyone who can edit workflows can also read the secrets.

**Secrets** (**Settings > Secrets and variables > Actions > New repository secret**):

| Secret | Value |
|---|---|
| `SIGNING_P12_BASE64` | the certificate with its private key, `cert.p12`, base64-encoded |
| `SIGNING_P12_PASSWORD` | its password |
| `SIGNING_PROFILES_TAR_BASE64` | a tar of the `.mobileprovision` files (any folders inside; xz-compressed recommended), base64-encoded |
| `TEAM_ID` | your Apple team ID (10 characters) |

Optional repository variable: `MAIN_APP_BUNDLE_IDENTIFIER` (default `com.<TEAM_ID>.loopkit`).

With the [GitHub CLI](https://cli.github.com), from the folder described in the README (nothing is pasted, nothing goes
into the shell's history):

```sh
cd ~/loop-signing
base64 < cert.p12 | gh secret set SIGNING_P12_BASE64 --repo you/loop-linux-build
gh secret set SIGNING_P12_PASSWORD --repo you/loop-linux-build < cert.password
tar -cJf - profiles | base64 | gh secret set SIGNING_PROFILES_TAR_BASE64 --repo you/loop-linux-build
gh secret set TEAM_ID --repo you/loop-linux-build --body ABCDE12345
```

A secret can hold at most 48 KB. Six profiles usually fit when compressed with xz (`-J`), since they share Apple's
certificate chain; check with `tar -cJf - profiles | base64 | wc -c`.

**Start it:** **Actions** > **Build Loop** > **Run workflow**, `build_target` = `device`, tick `device_build_ack`.

**What the workflow does with the secrets.** Only in the build job, after Xcode is in place, it decodes them into a
0700 folder under the runner's temporary folder (files 0600, only the `.mobileprovision` files kept from the tar),
masks the password in the log, and gives `build-in-docker.sh` that folder's path as `SIGNING_DIR`. The container
mounts it read-only; the values are never command-line arguments, container variables or log lines. A step that runs
even after a failure deletes the folder, and it is never part of the artifact. The artifact then contains `Loop.ipa`,
`build.log` and `revision.txt`, kept for 14 days.

**Not yet tested on GitHub's runners**: the device build, real signing, and installing the result on a phone (see the
README).

## Time and cost

- Expect roughly 1 to 3 hours: about 10 to 20 minutes for cleanup and getting Xcode, the rest for setup and the build.
  The first run is not faster or slower than later ones (see Caching). This is an estimate; it has not been measured.
- Get Xcode (one-off): a few minutes to build the Docker image, then the download from Apple.
- Standard GitHub-hosted runners (`ubuntu-latest`) are free in public repositories. In private repositories the
  runs use your included minutes, then are billed.
- Larger runners are paid in every repository. You only need one if the standard runner runs out of disk or time.

## Caching: only Xcode.xip

The build downloads about 30 GB (toolchain, SDK parts, dependencies). GitHub's cache holds at most 10 GB per
repository and removes old entries, so that would not fit, and saving and restoring tens of gigabytes would take about
as long as downloading it again. A wrong or stale cache could also break the build quietly. So every build starts
clean, except for Xcode.xip, which comes from the cache entry Get Xcode made (a fixed version, checked by x86Sim
against Apple's signature when it was downloaded).

## If it fails

- Read `build.log` in the artifact first.
- "No Xcode": run **Get Xcode (one-off)** (again), with the same `xcode_version`.
- Get Xcode: "the sign-in to Apple failed": check the secrets; a code is valid once and for a few minutes, so make a
  new one and run it again right away.
- "No space left on device": the runner is too small; use a larger runner.
- Download error with `XCODE_XIP_URL`: the URL has expired or is wrong; make a new one and update the secret.
- More hints: [TROUBLESHOOTING.md](TROUBLESHOOTING.md).
