# Build Loop with GitHub Actions

Two workflows, in the **Actions** tab of your copy of this repository:

| Workflow | When | What it does |
|---|---|---|
| **1 · Get Xcode (one time)** (`.github/workflows/get-xcode.yml`) | by hand, once; again only when Build Loop says so | puts Xcode in the repository's GitHub Actions cache: by default the Xcode installed on GitHub's macOS runner (no Apple ID), or Xcode.xip downloaded from Apple with your Apple ID |
| **2 · Build Loop** (`.github/workflows/build-loop.yml`) | by hand, and on its own every 3 days | builds Loop with that Xcode and gives you `Loop.app.tar.gz` as a download |

Build Loop runs `build-in-docker.sh`, the same script you would run on your own Linux computer. Instead of the cache,
Xcode.xip can also come from your own private download URL ([Or: your own URL](#or-your-own-url)). Build Loop itself
never uses Apple ID secrets and never signs in to Apple. Only a signed build with your Loop browser-build secrets
contacts Apple: fastlane match checks your certificate and profiles there, read-only, with your App Store Connect API
key.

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

**The very first run** also builds this project's Docker image (about 13 minutes, see [The Docker images](#the-docker-images))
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
   run 1 · Get Xcode again. For a device build: the opt-in, and with the browser-build secrets that all six are set.
2. **Docker images** (seconds, or about 13 minutes for the base image and 25 for the tools image after a change):
   see [The Docker images](#the-docker-images).
3. **Build Loop**:
   1. For a device build with the browser-build secrets: installs fastlane and fetches the signing files with fastlane
      match, read-only ([below](#using-your-existing-loop-browser-build-secrets)).
   2. Frees disk space (removes Android SDK, .NET, GHC, CodeQL and unused Docker images) to get from about 14 GB to
      about 50 GB free, and prints `df` before and after.
   3. Restores Xcode from the cache (exact keys; no other version or build is used), in this order:
      - Xcode.app from GitHub's macOS runner: checks the archive's SHA-256, unpacks it and deletes the archive.
      - Xcode.xip from Apple: checks its SHA-256 against the one 1 · Get Xcode recorded right after x86Sim checked
        Apple's signature (an entry made before this check existed has none and is used as it is).
      - Without a cache entry it downloads Xcode.xip from `XCODE_XIP_URL`.
   4. Pulls the tools image (the base image if there is no tools image) and runs `build-in-docker.sh` with it
      (`LOOP_IMAGE`, `LOOP_VOLUME=none`), `BUILD_ONLY=1`, your `branch` and `loop_workspace`. In the tools image the
      setup only adds the iOS SDK from Xcode; then Loop is built.
   5. For a device build: deletes the signing files (also after a failure), shows what was signed, and deletes
      `Loop.ipa` unless the repository is private and `keep_ipa` is ticked ([Signed builds](#signed-builds-for-a-real-iphone)).
   6. Writes a **summary** on the run's page: what was built (LoopWorkspace, branch, commit), Xcode version, Docker
      image, artifact name, duration, whether Loop's tests ran, the result, and the safety note.
   7. Uploads the results as an artifact, also when the build failed or timed out, so you can read the logs:
      `Loop.app.tar.gz` (a device build: `signing-summary.md`, and `Loop.ipa` only if kept), `SAFETY-NOTICE.txt`,
      `build.log`, `container.log`, `revision.txt`, and with tests `loop-tests.txt` and `test.log`. Kept for 14 days.
      The artifact is called `loop-linux-build-simulator-<run>-<attempt>` (device builds: `…-device-logs-…`, or
      `…-device-ipa-…` when the `.ipa` is kept).

**Robustness.** Every step has its own time limit (the build 4 hours, the job 5 hours); downloads, image pulls and
pushes are retried; one Build Loop run at a time per branch (later runs wait, none is cancelled). The app also records
which run built it ([build details](HOW-IT-WORKS.md#safety-note-and-build-details)).

**Permissions.** None by default. The first job may list the caches (`actions: read`; listing does not count as
using an entry) and read the repository (`contents: read`, for the table of Xcode builds); only the image job may
push packages (`packages: write`); the build job may read the repository and pull the image (`contents: read`,
`packages: read`). 1 · Get Xcode's jobs may only read the repository (`contents: read`).

## The Docker images

Two images, both in this repository's **GitHub Container Registry**, in the package `loop-linux-build`:

| Image | What is in it | Tag | Build time |
|---|---|---|---|
| base | Ubuntu's packages (from the pinned snapshot) and this project's scripts (`Dockerfile`) | `ghcr.io/<owner>/loop-linux-build:<tag>`, a hash of the `Dockerfile` and the files it copies (the scripts `*.sh` and `tools/`) | about 13 minutes |
| tools | the base image, plus what the setup installs that needs no Xcode, installed by `prepare-tools.sh` as the `builder` user (`Dockerfile.tools`): Swift from the pinned swift.org archive (SHA-256 checked), the simulator tool's pinned AppImage (checked, unpacked), and the steps of x86Sim's `x86sim dev setup` before its iOS SDK step: x86Sim's Swift compiler changes, xtool (built from source), rcodesign, ipsw, pymobiledevice3, then Swift Build and CocoaPods | `…:tools-<tag>`, a hash of the base image's tag and `Dockerfile.tools` | about 25 minutes (not measured yet) |

`.github/scripts/loop-image.sh tag` and `tools-tag` print the tags. The image job builds and pushes an image only when
no image with its tag exists, that is after a change to one of its files; all other runs pull it. Old tags are not
deleted automatically: remove them under your profile's or organization's **Packages** if you like.

**What the tools image saves.** In the base image every run first spends about 20 minutes on setup: downloading Swift
(1.1 GB), unpacking the simulator tool, and x86Sim's `dev setup` building xtool and installing its other tools. In the
tools image all of that is done, and `setup-linux.sh` skips it: a run only adds the iOS SDK from Xcode (x86Sim's
`dev setup sdk`, which needs Xcode and so cannot be in an image) and builds Loop. The build job runs it with
`LOOP_VOLUME=none` (no Docker volume), so the tools are used where they are in the image rather than copied into a new
volume (about 6 GB less on the runner's disk). If the tools image does not build, the image job says so in a warning
and the run uses the base image, as before. To skip the tools image altogether, set the repository variable
`LOOP_TOOLS_IMAGE` to `off`. These times are estimates; they have not been measured on GitHub's runners yet.

**No Apple software in either image.** Xcode is only ever mounted at run time, read-only. Before an image is pushed,
`.github/scripts/no-apple-software.sh` lists every path in it (`docker export`; nothing in the image is run) and stops
the job if it finds Xcode, `Xcode.xip`, an iOS SDK or simulator runtime, or anything x86Sim makes from them (its Darwin
SDK and the cache of it, Apple's simulator parts, Xcode's device models). Nothing is pushed then. No secrets either.

**Keep the package public.** Its visibility follows GitHub's rules for packages (a package published from a workflow is
linked to the repository; a new one may start private). Public packages cost nothing, while a private one counts
against your account's storage (the base image is 2 to 3 GB, the tools image several GB more). The image job checks
after every run whether both images can be pulled without logging in, and warns if not ("cannot be pulled without
logging in"). To check yourself, while logged out of `ghcr.io` (`docker logout ghcr.io`):

```sh
docker manifest inspect ghcr.io/<owner>/loop-linux-build:<tag>          # the base image
docker manifest inspect ghcr.io/<owner>/loop-linux-build:tools-<tag>    # the tools image
```

Both must print the manifest, not "unauthorized". To make it public: your profile's (or organization's) **Packages** >
`loop-linux-build` > **Package settings** > **Danger Zone** > **Change visibility** > **Public**. One setting covers
both images (they are one package).

On your own computer nothing changes: `build-in-docker.sh` builds the base image itself unless you set `LOOP_IMAGE`,
and keeps the home folder in the volume `loop-linux-home` unless you set `LOOP_VOLUME`.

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
- `signing_secrets` (device builds): `loop-browser-build` (default, your LoopWorkspace browser-build secrets) or
  `signing-files`
- `keep_ipa` (device builds, private repositories only): keep the signed `Loop.ipa` in the artifact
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
> artifacts. In a public repository that is everyone. That is why the signed `Loop.ipa` is **never** kept in a public
> repository's artifact: the run checks it, shows what was signed, and deletes it. In a public repository the run also
> warns at the start, the summary says so in bold, and the artifact's name ends in `-PUBLIC-anyone-can-download`.
> Anyone who can edit workflows can also read the secrets.

The signing files come from one of two places (input `signing_secrets`):

- `loop-browser-build` (the default): **your Loop browser-build secrets**, the six you already use for LoopKit's
  browser build. [Below](#using-your-existing-loop-browser-build-secrets).
- `signing-files`: a certificate and profiles you made yourself, as secrets. [Further below](#or-your-own-certificate-and-profiles-as-secrets).

**No upload, and no `.ipa` by default.** After signing and checking, the run's summary (and the log) shows what was
signed: the certificate's name and end date (never its key or password), each bundle ID with its profile, the profile's
kind and expiry, and the entitlements checked. Then `Loop.ipa` is **deleted**, and the summary says why. It stays in
the artifact only if the repository is **private** and you tick **`keep_ipa`**. Nothing is uploaded to TestFlight or
App Store Connect: this project does not do that (yet). An `.ipa` signed with App Store profiles (as from your
browser-build secrets) installs only through TestFlight.

### Using your existing Loop browser-build secrets

For anyone who already builds Loop with LoopKit's browser build (a LoopWorkspace fork on GitHub, and TestFlight). You
already have an Apple Developer membership, the six secrets, the identifiers and App Group, and a Distribution
certificate and App Store profiles in your private `Match-Secrets` repository. This workflow reuses them as they are.

1. **Where.** Put your copy of this repository under the same GitHub account or organization as your LoopWorkspace
   fork: that is where `Match-Secrets` is. (Elsewhere: set the repository variable `MATCH_SECRETS_REPO` to
   `owner/Match-Secrets`.) Make the repository **private**.
2. **The six secrets.** Under **Settings > Secrets and variables > Actions > New repository secret**, add the same six
   secrets as in your LoopWorkspace fork, with the same names and values:

   | Secret | What it is |
   |---|---|
   | `TEAMID` | your Apple Developer team ID (10 characters) |
   | `FASTLANE_KEY_ID` | the Key ID of your App Store Connect API key |
   | `FASTLANE_ISSUER_ID` | the Issuer ID shown with your API keys |
   | `FASTLANE_KEY` | the whole text of the key's `.p8` file, `-----BEGIN PRIVATE KEY-----` and `-----END PRIVATE KEY-----` lines included |
   | `GH_PAT` | your GitHub personal access token (it reads `Match-Secrets`) |
   | `MATCH_PASSWORD` | the password `Match-Secrets` is encrypted with |

   If you keep them as **organization** secrets, give this repository access to them instead. GitHub never shows a
   secret's value again, so use the copies you saved when you set up the browser build. LoopDocs explains each one
   (browser build, secrets: <https://loopkit.github.io/loopdocs/browser/secrets/>), as does LoopWorkspace's
   `fastlane/testflight.md` ("Save 6 Secrets").
3. **Leave `MAIN_APP_BUNDLE_IDENTIFIER` unset.** The app then gets the browser build's bundle IDs,
   `com.<TEAMID>.loopkit.Loop` and those below it, and its App Group, `group.com.<TEAMID>.loopkit.LoopGroup`: the ones
   your profiles are for.
4. **Run it:** **Actions** > **2 · Build Loop** > **Run workflow**: `build_target` = `device`, tick
   `device_build_ack`, `signing_secrets` = `loop-browser-build` (the default). Tick `keep_ipa` only if you want the
   `.ipa` in a private repository's artifact.
5. **Read the summary** of the run: what was signed, and that `Loop.ipa` was deleted (or kept).

If a secret is missing, the run stops within seconds, in its first job, and names it. If the certificate has expired
or a profile is missing, run LoopWorkspace's **3. Create Certificates** (after **2. Add Identifiers**) in your fork as
usual, then run this again.

**Making the secrets for the first time** is LoopWorkspace's setup: LoopDocs and LoopWorkspace's
`fastlane/testflight.md`. Creating an **App Store Connect API key** needs the **Account Holder or Admin** role in
your Apple Developer team. The time-sensitive notifications capability of the Loop identifier is a manual step there;
without it the check before signing names that entitlement.

**What the workflow does with them.**

1. In the first job: checks that the six are set and well-formed, and masks them in the log. Nothing else.
2. In the build job, before Xcode and the build: installs fastlane **2.240.1** (the version LoopWorkspace pins) on the
   Linux runner, checks with `GH_PAT` that `Match-Secrets` is private (as LoopWorkspace requires), and runs fastlane
   **match read-only**, type `appstore`, for the six bundle IDs of LoopWorkspace's `Fastfile`. Read-only: match creates,
   renews and revokes nothing, in `Match-Secrets` or at Apple.
3. Packs the certificate and its key as `cert.p12` with a **new random password** in `cert.password`, and the profiles
   into `profiles/`, in a 0700 folder under the runner's temporary folder (files 0600). That folder is `SIGNING_DIR`
   for the build, mounted read-only into the container.
4. The secrets are masked first, and never command-line arguments or log lines: fastlane, git and gh get them in their
   environment (git's authorization as git configuration in the environment, not on its command line, as
   LoopWorkspace's would), openssl reads the new password from its file. match's working folder (its copy of
   `Match-Secrets`) is deleted when the step ends, also after a failure.
5. A step that runs even after a failure deletes the signing folder. It is never part of the artifact.

### Or: your own certificate and profiles, as secrets

With `signing_secrets` = `signing-files`, and these secrets (**Settings > Secrets and variables > Actions > New
repository secret**):

| Secret | Value |
|---|---|
| `SIGNING_P12_BASE64` | the certificate with its private key, `cert.p12`, base64-encoded |
| `SIGNING_P12_PASSWORD` | its password |
| `SIGNING_PROFILES_TAR_BASE64` | a tar of the `.mobileprovision` files (any folders inside; xz-compressed recommended), base64-encoded |
| `TEAM_ID` | your Apple team ID (10 characters) |

Optional repository variable: `MAIN_APP_BUNDLE_IDENTIFIER` (default `com.<TEAM_ID>.loopkit`; Loop adds `.Loop`).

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

**Start it:** **Actions** > **2 · Build Loop** > **Run workflow**, `build_target` = `device`, tick `device_build_ack`,
`signing_secrets` = `signing-files`. `loop_tests` = `run` makes passing tests a condition for the device build (the
gate; not verified yet), `skip` says in the summary that they were skipped; the default, `off`, says that they did not
run. The same applies to the browser-build secrets.

**What the workflow does with the secrets.** Only in the build job, after Xcode is in place, it decodes them into a
0700 folder under the runner's temporary folder (files 0600, only the `.mobileprovision` files kept from the tar),
masks the password in the log, and gives `build-in-docker.sh` that folder's path as `SIGNING_DIR`. The container
mounts it read-only; the values are never command-line arguments, container variables or log lines. A step that runs
even after a failure deletes the folder, and it is never part of the artifact. The artifact then contains
`signing-summary.md`, `SAFETY-NOTICE.txt` (with the device warning) and the logs, kept for 14 days, and `Loop.ipa` only
in a private repository with `keep_ipa`.

**Not yet tested on GitHub's runners**: the device build, real signing, fastlane match on the Linux runner against a
real `Match-Secrets`, and installing the result on a phone (see [Signed builds for a real iPhone](SIGNING.md)). Run it
first in a private repository, and read the log of the match step.

## Time and cost

- Expect roughly 1 to 3 hours per build: about 10 to 20 minutes for cleanup, Xcode and the image, the rest for setup
  and the build. With the tools image the setup is about 20 minutes shorter (no Swift download, no xtool build). These
  are estimates; they have not been measured on GitHub's runners.
- The image job: under a minute when both images exist; after a change to the Dockerfile or the scripts, about 13
  minutes for the base image plus about 25 for the tools image (once; every later run saves its 20 minutes).
- 1 · Get Xcode from GitHub's macOS runner: once, on a macOS runner (checks, packing and saving about 10 GB of
  Xcode.app; not measured yet). With an Apple ID: no Docker image; it signs in to Apple within a couple of minutes of
  the start (so a fresh verification code is still valid), then downloads Xcode.xip (about 3.5 GB).
- Standard GitHub-hosted runners (`ubuntu-latest`, and the macOS runner `xcode-27`) are free in public repositories.
  In private repositories the runs, the scheduled ones every 3 days included, use your included minutes, then are
  billed per minute (macOS minutes at a higher rate); GitHub Container Registry storage of private images counts
  towards your packages storage.
- Larger runners are paid in every repository. You only need one if the standard runner runs out of disk or time.

## Caching: only Xcode (and the images)

The build downloads about 30 GB (toolchain, SDK parts, dependencies). GitHub's cache holds at most 10 GB per
repository and removes old entries, so that would not fit, and saving and restoring tens of gigabytes would take about
as long as downloading it again. A wrong or stale cache could also break the build quietly. So every build starts
clean, except for Xcode from the cache entry 1 · Get Xcode made (a fixed version and build, whose Apple signature was
checked when it was saved; Build Loop checks the SHA-256 recorded then, at every restore) and the Docker images from
GitHub Container Registry (tagged by the hash of what goes into them; the tools image holds the pinned Swift and
simulator tool, and x86Sim's tools at the versions x86Sim pins).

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
- "The tools image did not build" (a warning in the image job): the run goes on with the base image, about 20 minutes
  slower. Read the image job's log; until it is fixed, the repository variable `LOOP_TOOLS_IMAGE` = `off` skips the
  attempt.
- "Apple software found" in the image job: a change put Xcode or a file made from it into an image. Nothing was
  pushed; undo that change.
- "cannot be pulled without logging in": the package is private; make it public ([The Docker images](#the-docker-images)).
- "No space left on device": the runner is too small; use a larger runner (or leave `loop_tests` off).
- Download error with `XCODE_XIP_URL`: the URL has expired or is wrong; make a new one and update the secret.
- Device build, "The secret … is not set": add that secret with the value from your LoopWorkspace browser build
  ([the six secrets](#using-your-existing-loop-browser-build-secrets)).
- Device build, "Could not read the repository …/Match-Secrets": `GH_PAT` lacks the `repo` scope, or `Match-Secrets` is
  under another account (set the variable `MATCH_SECRETS_REPO`), or it does not exist yet (run LoopWorkspace's
  workflows once).
- Device build, "fastlane match could not fetch …": usually `MATCH_PASSWORD`, an expired certificate (run LoopWorkspace's
  **3. Create Certificates**), or Apple's program license agreement waiting to be accepted. Nothing was changed: match
  ran read-only. LoopDocs' list of browser-build errors: <https://loopkit.github.io/loopdocs/browser/bb-errors/>.
- More hints: [TROUBLESHOOTING.md](TROUBLESHOOTING.md).
