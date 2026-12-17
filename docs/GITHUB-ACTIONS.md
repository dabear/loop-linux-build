# Build Loop with GitHub Actions

Two workflows, in the **Actions** tab of your copy of this repository:

| Workflow | When | What it does |
|---|---|---|
| **1 · Get Xcode (one time)** (`.github/workflows/get-xcode.yml`) | by hand, once; again only when Build Loop says so | puts Xcode in the repository's GitHub Actions cache: by default the Xcode installed on GitHub's macOS runner (no Apple ID), or Xcode.xip downloaded from Apple with your Apple ID |
| **2 · Build Loop** (`.github/workflows/build-loop.yml`) | by hand, and on its own every 3 days | builds Loop with that Xcode and gives you `Loop.app.tar.gz` as a download |

Build Loop runs `build-in-docker.sh`, the same script you would run on your own Linux computer. Instead of the cache,
Xcode.xip can also come from your own private download URL ([Or: your own URL](#or-your-own-url)). Build Loop itself
never uses Apple ID secrets and never signs in to Apple.

> **License caveat. Read this first.** Apple's Xcode and iOS SDK license (the
> [Xcode and Apple SDKs Agreement](https://www.apple.com/legal/sla/docs/xcode.pdf)) allows their use on Apple-branded
> computers. These workflows use the iOS SDK on GitHub's Linux machines, which is outside those terms, whichever way
> Xcode got into the cache. This project does not give legal advice and does not decide this for you: read Apple's
> license and decide for yourself whether you may do this. Do not share Xcode or the SDK with others.

> **Not for dosing.** A simulator build is for development and testing only, not for real diabetes management. Every
> build is made with a toolchain that neither Apple nor LoopKit has validated: test it before you rely on it. This is
> not medical advice; talk to your care team about any change to your therapy. Signed builds for a real iPhone are an
> opt-in with their own warning: [Signed builds for a real iPhone](#signed-builds-for-a-real-iphone).

> **Public repositories.** Anyone can download the artifacts (the built app and its logs) of a public repository's
> runs. The cache is not public: only this repository's workflows can read it. But workflows started by pull
> requests can too, also those from forks; that is why neither workflow ever runs on pull requests. Do not add a
> `pull_request` trigger. For device builds use a private repository ([below](#signed-builds-for-a-real-iphone)).

## Get Xcode from GitHub's macOS runner (one time, the default)

GitHub's macOS runner with the label `xcode-27` (image "macOS 27") has Xcode installed: 27.0 at
`/Applications/Xcode_27.app`, also 27.1 (its default), 27.2 and 27.3. LoopKit's own LoopWorkspace build uses this
runner too. **1 · Get Xcode (one time)** copies the pinned one into the cache. No Apple ID, no secrets.

1. **Actions** tab > **1 · Get Xcode (one time)** > **Run workflow**, on the default branch:
   - `source`: `github-macos-runner` (the default)
   - `xcode_version`: `27.0` (the default; others only if they are in the [table of builds](VERSIONS.md#xcode-builds))
   - `accept_apple_terms`: tick it only if you have read Apple's agreement and accept it (see the caveat above).
     Without it the run stops and saves nothing.
2. When it is done, run **2 · Build Loop** with the same `xcode_version`.

What the run does, on the macOS runner (`.github/scripts/xcode-app.sh`):

1. If the cache already has the entry (exact key), it stops: nothing to do.
2. Finds the Xcode for `xcode_version` and checks that its build (`ProductBuildVersion` in `Contents/version.plist`)
   is the pinned one: `27A266a` for 27.0. Another build stops the run; the message says what it found.
3. Checks that it is Apple's:
   - `spctl --assess --type execute -vv` (Gatekeeper) must say `accepted` with `source=Apple`. If Gatekeeper is off on
     the runner, the run turns it on first (the runner is thrown away afterwards).
   - `codesign -dvv` must show the identifier `com.apple.dt.Xcode`, the chain *Software Signing* < *Apple Code Signing
     Certification Authority* < *Apple Root CA*, and `TeamIdentifier=59GAB85EFG` (Apple's team ID for Xcode). The run
     prints the value it sees; a different one stops it.
   - Not done: `codesign --verify --deep`, which hashes every file of Xcode and takes too long. `codesign -dvv` reads
     the signature; it does not re-hash the files.
4. Packs the whole `Xcode.app` with `tar` (symlinks and permissions kept; zstd if the runner has it, else gzip), writes
   a `.sha256` file beside it, prints the sizes, and saves both in the cache under `xcode-app-<version>-<build>`, for
   example `xcode-app-27.0-27A266a` (path `~/xcode-app`).

**Size.** Xcode.app is about 10 GB on disk; the archive is smaller (zstd), and the run stops before saving if it is
over 9.5 GB, since GitHub's cache holds 10 GB per repository. Nothing is left out: x86Sim's SDK setup always reads the
iPhoneOS and MacOSX platforms, Loop's watch app needs the watchOS ones, and nothing in x86Sim's documentation shows
that the other platforms or the documentation are unused. Keep only one Xcode entry: if you also have an old
`xcode-xip-…` entry, delete it under **Actions > Caches** once Build Loop works with the new one.

**Build Loop** restores this entry first, checks the archive against its SHA-256 and unpacks Xcode.app on the Linux
runner (after freeing disk space). If it has no such entry, it uses `xcode-xip-<xcode_version>` (Apple ID source),
then `XCODE_XIP_URL`.

**Cost.** Standard macOS runners are free in public repositories. In private repositories they are billed per minute,
at a higher rate than Linux runners. This workflow runs once (expect well under an hour; not measured yet), and again
only when the cache entry is gone.

## Or: get Xcode with your Apple ID (one time)

**1 · Get Xcode (one time)** with `source` set to `apple-id`. It runs only when you start it. It signs in to Apple with x86Sim's own sign-in
(`get-xcode.sh --docker`, as on your own computer), downloads Xcode.xip and saves it in this repository's GitHub
Actions cache. If the cache already has that version, it does nothing; it never replaces or deletes a cache entry.

1. **Set two secrets** (**Settings > Secrets and variables > Actions > New repository secret**):

   | Secret | Value |
   |---|---|
   | `APPLE_ID` | your Apple ID's email address. A free Apple ID is enough; use a separate one just for this if you prefer |
   | `APPLE_ID_PASSWORD` | its password |

   A new Apple ID may first need to accept the Apple Developer Agreement once at <https://developer.apple.com/account>.
2. **Make a verification code** just before you start (the run signs in within a couple of minutes), on a device signed in with that Apple ID:
   - iPhone or iPad: **Settings > your name > Sign-In & Security > Two-Factor Authentication > Get Verification Code**
   - Mac: **System Settings > your name > Sign-In & Security > Two-Factor Authentication > Get Verification Code**

   A code works once and for a few minutes, so start the workflow right away.
3. **Actions** tab > **1 · Get Xcode (one time)** > **Run workflow**, on the default branch. Fill in:
   - `source`: `apple-id`
   - `xcode_version`: default `27.0` (matches the default iOS runtime). If Apple lists the release without the `.0`,
     use `27`, and use the same value in Build Loop.
   - `two_factor_code`: the code from step 2. The workflow masks it in the log first thing, and deletes its copy at
     the end, also when the run fails. (A code works once and only for minutes, and is of no use without the
     password, which stays a secret; that is why it is an input and not a secret.)
   - `accept_apple_terms`: tick it only if you have read Apple's agreement and accept it (see the caveat above).
     Without it the workflow stops and downloads nothing.
4. When it is done, run **2 · Build Loop** with the same `xcode_version`.

**The very first run** also builds this project's Docker image (about 13 minutes, see [The Docker image](#the-docker-image))
before it signs in, and a code may not last that long. If the sign-in then fails, make a new code and run it again:
the image is ready by then, and the sign-in starts within a few minutes. The run warns you when this applies.

The cache key is `xcode-xip-<xcode_version>`, for example `xcode-xip-27.0`; the cached path is `~/xcode` on the
runner, with `Xcode.xip.sha256` beside the .xip. You can see the entry under **Actions > Caches**.

**Where things are kept.** Xcode.xip only in the cache entry. Apple's sign-in session lives in the container on the
runner and is removed with it; the password is never written anywhere but a temporary 0600 file that is deleted. The
secrets stay in GitHub until you delete them (**Settings > Secrets and variables > Actions**). Anyone who can edit
workflows in the repository can read secrets, so use a private repository, or a separate Apple ID.

## The cache entry's lifetime

GitHub deletes a cache entry that has not been used for **7 days**, and the oldest ones when a repository's caches
pass 10 GB (Xcode is several GB). Every Build Loop run uses (restores) the entry. So Build Loop runs on its own
**every 3 days** (days 1, 4, 7, … of each month, 05:17 UTC): that keeps the entry alive with room for a scheduled run
that GitHub delays or skips. Nothing else is needed; never delete the entry by hand while it works.

When the entry is gone anyway (a pause, schedules turned off, the 10 GB limit), Build Loop stops in its first step with
"No Xcode … Run the workflow "1 · Get Xcode (one time)" again". Run it again (with `source` `apple-id`, make a new
code first).

Two things that stop the schedule: GitHub turns off scheduled workflows in a **public** repository after 60 days
without activity in it (a push, for example); turn it on again under **Actions > 2 · Build Loop**. And schedules run
only on the default branch. Caches are per branch; entries made on the default branch are seen by all branches, so run
Get Xcode on the default branch.

Each scheduled run is a full build (see [Time and cost](#time-and-cost)). To turn the schedule off, remove the
`schedule:` lines in `build-loop.yml`; then run Build Loop by hand at least once a week to keep the entry.

## What Build Loop does

Three jobs, one after the other:

1. **Check Xcode and the inputs** (seconds): is `xcode-app-<xcode_version>-<build>` or `xcode-xip-<xcode_version>`
   in the cache? If neither, and there is no `XCODE_XIP_URL` secret, it stops right here with an error that says to
   run 1 · Get Xcode again. For a device build: the opt-in.
2. **Docker image** (seconds, or about 13 minutes when it changed): see [The Docker image](#the-docker-image).
3. **Build Loop**:
   1. Frees disk space (removes Android SDK, .NET, GHC, CodeQL and unused Docker images) to get from about 14 GB to
      about 50 GB free, and prints `df` before and after.
   2. Restores Xcode from the cache (exact keys; no other version or build is used), in this order:
      - Xcode.app from GitHub's macOS runner: checks the archive's SHA-256, unpacks it and deletes the archive.
      - Xcode.xip from Apple: checks its SHA-256 against the one 1 · Get Xcode recorded right after x86Sim checked
        Apple's signature (an entry made before this check existed has none and is used as it is).
      - Without a cache entry it downloads Xcode.xip from `XCODE_XIP_URL`.
   3. Pulls the Docker image and runs `build-in-docker.sh` with it (`LOOP_IMAGE`), `BUILD_ONLY=1`, your `branch` and
      `loop_workspace`.
   4. Writes a **summary** on the run's page: what was built (LoopWorkspace, branch, commit), Xcode version, Docker
      image, artifact name, duration, whether Loop's tests ran, the result, and the safety note.
   5. Uploads the results as an artifact, also when the build failed or timed out, so you can read the logs:
      `Loop.app.tar.gz` (or `Loop.ipa`), `SAFETY-NOTICE.txt`, `build.log`, `container.log`, `revision.txt`, and with
      tests `loop-tests.txt` and `test.log`. Kept for 14 days. The artifact is called
      `loop-linux-build-simulator-<run>-<attempt>`.

**Robustness.** Every step has its own time limit (the build 4 hours, the job 5 hours); downloads, image pulls and
pushes are retried; one Build Loop run at a time per branch (later runs wait, none is cancelled). The app also records
which run built it ([build details](HOW-IT-WORKS.md#safety-note-and-build-details)).

**Permissions.** None by default. The first job may list the caches (`actions: read`; listing does not count as
using an entry) and read the repository (`contents: read`, for the table of Xcode builds); only the image job may
push packages (`packages: write`); the build job may read the repository and pull the image (`contents: read`,
`packages: read`). 1 · Get Xcode's jobs may only read the repository (`contents: read`).

## The Docker image

Building the image from Ubuntu's pinned package snapshot takes about 13 minutes, so it is built once and kept in this
repository's **GitHub Container Registry**: `ghcr.io/<owner>/loop-linux-build:<tag>`, where the tag is a hash of the
`Dockerfile` and the files it copies (the scripts `*.sh` and `tools/`; `.github/scripts/loop-image.sh tag` prints it).
The image job pushes it only when no image with that tag exists, that is after a change to one of those files; all
other runs, of both workflows, pull it. Old tags are not deleted automatically: remove them under your profile's or
organization's **Packages** if you like.

The image holds Ubuntu's packages and this project's scripts: no Apple software and no secrets (Xcode is mounted at run
time). Its visibility follows GitHub's rules for packages (a package published from a workflow is linked to the
repository). **Keep it public**: public packages cost nothing, while a private one counts against your account's
storage (the image is 2 to 3 GB). Check with `docker pull ghcr.io/<owner>/loop-linux-build:<tag>` while logged
out, or under the package's settings. On your own computer
nothing changes: `build-in-docker.sh` builds the image itself unless you set `LOOP_IMAGE`.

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

**Actions** tab > **2 · Build Loop** > **Run workflow**. Choose:

- `branch`: branch or tag of LoopWorkspace (empty: the `LOOP_BRANCH` variable, else `dev`)
- `loop_workspace`: LoopWorkspace git URL, to build a fork (empty: the `LOOP_WORKSPACE` variable, else
  `https://github.com/LoopKit/LoopWorkspace.git`)
- `xcode_version`: the Xcode version in the cache (default `27.0`)
- `build_target`: `simulator` (default) or `device`, and `device_build_ack` for a device build (see
  [Signed builds for a real iPhone](#signed-builds-for-a-real-iphone))
- `loop_tests`: `off` (default), `run` or `skip`: Loop's unit tests
  ([Loop's unit tests](HOW-IT-WORKS.md#loops-unit-tests-optional)). `run` is not verified yet and adds the iOS runtime
  (about 35 GB on disk), which may not fit on a standard runner.

## Get the app and run it on a Mac

1. Open the finished run. The summary at the top says what was built; download the artifact named there, at the
   bottom of the page.
2. Unzip it. It contains `Loop.app.tar.gz`, `SAFETY-NOTICE.txt`, `build.log`, `container.log` and `revision.txt`.
3. On a Mac with Xcode, in a checkout of this repository:

   ```
   ./run-in-apple-simulator.sh path/to/Loop.app.tar.gz
   ```

   This installs the app on a freshly erased iPhone in Apple's Simulator. The Simulator runs the app's code as your
   user: run only apps from your own runs.

## Signed builds for a real iPhone

With `build_target` set to `device`, Build Loop makes a signed `Loop.ipa` for real iPhones with your certificate and
provisioning profiles ([Signed builds for a real iPhone](SIGNING.md#signed-builds-for-a-real-iphone): what
you need, which profiles, what is checked).

> **Read this first.** Loop is an automated insulin dosing app. This build uses a toolchain that neither Apple nor
> LoopKit has validated: swift.org's Swift compiler with x86Sim's changes, and Linux stand-ins for Xcode's tools. A
> wrong build can dose wrongly. Test it thoroughly before you rely on it. This is not medical advice; talk to your care
> team about any change to your therapy. The run stops unless you tick `device_build_ack`, and it repeats this warning
> in the log and in the summary.

> **Use a private repository for device builds.** Anyone with read access to a repository can download its workflow
> artifacts. In a public repository that is everyone, so your signed `Loop.ipa` (with your team ID and profiles
> embedded) would be public. In a public repository the run warns at the start, the summary says so in bold, and the
> artifact's name ends in `-PUBLIC-anyone-can-download`. Anyone who can edit workflows can also read the secrets.

**Secrets** (**Settings > Secrets and variables > Actions > New repository secret**):

| Secret | Value |
|---|---|
| `SIGNING_P12_BASE64` | the certificate with its private key, `cert.p12`, base64-encoded |
| `SIGNING_P12_PASSWORD` | its password |
| `SIGNING_PROFILES_TAR_BASE64` | a tar of the `.mobileprovision` files (any folders inside; xz-compressed recommended), base64-encoded |
| `TEAM_ID` | your Apple team ID (10 characters) |

Optional repository variable: `MAIN_APP_BUNDLE_IDENTIFIER` (default `com.<TEAM_ID>.loopkit`).

With the [GitHub CLI](https://cli.github.com), from the folder described in [Signed builds](SIGNING.md) (nothing is pasted, nothing goes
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

**Start it:** **Actions** > **2 · Build Loop** > **Run workflow**, `build_target` = `device`, tick `device_build_ack`.
`loop_tests` = `run` makes passing tests a condition for the device build (the gate; not verified yet), `skip` says in
the summary that they were skipped; the default, `off`, says that they did not run.

**What the workflow does with the secrets.** Only in the build job, after Xcode is in place, it decodes them into a
0700 folder under the runner's temporary folder (files 0600, only the `.mobileprovision` files kept from the tar),
masks the password in the log, and gives `build-in-docker.sh` that folder's path as `SIGNING_DIR`. The container
mounts it read-only; the values are never command-line arguments, container variables or log lines. A step that runs
even after a failure deletes the folder, and it is never part of the artifact. The artifact then contains `Loop.ipa`,
`SAFETY-NOTICE.txt` (with the device warning) and the logs, kept for 14 days.

**Not yet tested on GitHub's runners**: the device build, real signing, and installing the result on a phone (see
[Signed builds for a real iPhone](SIGNING.md)).

## Time and cost

- Expect roughly 1 to 3 hours per build: about 10 to 20 minutes for cleanup, Xcode and the image, the rest for setup
  and the build. This is an estimate; it has not been measured on GitHub's runners.
- The image job: under a minute when the image exists, about 13 minutes when it is built (after a change to the
  Dockerfile or the scripts).
- 1 · Get Xcode from GitHub's macOS runner: once, on a macOS runner (checks, packing and saving about 10 GB of
  Xcode.app; not measured yet). With an Apple ID: no Docker image; it signs in to Apple within a couple of minutes of
  the start (so a fresh verification code is still valid), then downloads Xcode.xip (about 3.5 GB).
- Standard GitHub-hosted runners (`ubuntu-latest`, and the macOS runner `xcode-27`) are free in public repositories.
  In private repositories the runs, the scheduled ones every 3 days included, use your included minutes, then are
  billed per minute (macOS minutes at a higher rate); GitHub Container Registry storage of private images counts
  towards your packages storage.
- Larger runners are paid in every repository. You only need one if the standard runner runs out of disk or time.

## Caching: only Xcode (and the image)

The build downloads about 30 GB (toolchain, SDK parts, dependencies). GitHub's cache holds at most 10 GB per
repository and removes old entries, so that would not fit, and saving and restoring tens of gigabytes would take about
as long as downloading it again. A wrong or stale cache could also break the build quietly. So every build starts
clean, except for Xcode from the cache entry 1 · Get Xcode made (a fixed version and build, whose Apple signature was
checked when it was saved; Build Loop checks the SHA-256 recorded then, at every restore) and the Docker image from
GitHub Container Registry (tagged by the hash of what is in it).

## If it fails

- Read the run's summary, then `build.log` and `container.log` in the artifact.
- "No Xcode": run **1 · Get Xcode (one time)** (again), with the same `xcode_version`.
- "does not match the SHA-256 recorded": the cached Xcode is damaged. Delete the entry under **Actions > Caches**
  and run 1 · Get Xcode again.
- 1 · Get Xcode from the macOS runner: "is Xcode build …, but this project pins …": GitHub's image changed. Check the
  new build, then update the [table of builds](VERSIONS.md#xcode-builds), or use another `xcode_version`.
  "TeamIdentifier=…, but this project expects …" or another signature message: the Xcode on the runner is not signed
  the way Apple signs Xcode; nothing was saved. Check the printed values before changing anything.
- 1 · Get Xcode: "the sign-in to Apple failed": check the secrets; a code is valid once and for a few minutes, so make
  a new one and run it again right away (see [the very first run](#or-get-xcode-with-your-apple-id-one-time)).
- The image job fails to push ("denied", "permission"): a package `loop-linux-build` that already existed under your
  account (made some other way) must give this repository write access, in the package's settings under
  **Manage Actions access**; or delete that package and run again.
- "No space left on device": the runner is too small; use a larger runner (or leave `loop_tests` off).
- Download error with `XCODE_XIP_URL`: the URL has expired or is wrong; make a new one and update the secret.
- More hints: [TROUBLESHOOTING.md](TROUBLESHOOTING.md).
