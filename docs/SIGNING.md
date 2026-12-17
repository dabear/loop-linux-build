# Signed builds for a real iPhone

With `BUILD_TARGET=device` the build makes a Release build of Loop for real iPhones and signs it with your own
certificate and provisioning profiles, like LoopKit's own CI build: the result is `out/Loop.ipa`. Simulator builds stay
the default and are not changed by any of this.

> **Read this first.** Loop is an automated insulin dosing app. A device build made here uses a toolchain that neither
> Apple nor LoopKit has validated: swift.org's Swift compiler with x86Sim's changes, and Linux stand-ins for Xcode's
> tools (Swift Build behind x86Sim's `xcodebuild`, asset and storyboard compilers, `rcodesign` for signing). A wrong
> build can dose wrongly. Test it thoroughly, for example with a simulated pump and CGM, before you rely on it. This is
> not medical advice. Talk to your care team about any change to your therapy.
>
> Apple's terms: signing an app outside Xcode on a computer that is not a Mac is outside the Xcode and Apple SDKs
> Agreement, as for the SDK itself (see [Apple's terms](HOW-IT-WORKS.md#licenses-and-apples-terms)).

The build stops unless you set `DEVICE_BUILD_ACK=1`, and prints the warning above at the start and at the end.

## Using your existing Loop browser-build secrets

If you already build Loop with LoopKit's browser build (GitHub Actions in your LoopWorkspace fork, then TestFlight),
you already have everything a signed build needs: your Apple Developer membership, the six secrets, the identifiers,
the App Group, and a Distribution certificate with its App Store profiles in your private `Match-Secrets` repository.
The **2 · Build Loop** workflow here can use them as they are, on GitHub Actions:

1. Put your copy of this repository under the same GitHub account or organization as your LoopWorkspace fork (that is
   where `Match-Secrets` is). Make it **private**.
2. Give it the same six secrets as your LoopWorkspace fork, with the same names and values: `TEAMID`,
   `FASTLANE_KEY_ID`, `FASTLANE_ISSUER_ID`, `FASTLANE_KEY`, `GH_PAT`, `MATCH_PASSWORD` (**Settings > Secrets and
   variables > Actions**). If they are organization secrets, let this repository use them. GitHub does not show a
   secret's value again: use the copies you saved when you set up the browser build (LoopDocs, browser build, secrets:
   <https://loopkit.github.io/loopdocs/browser/secrets/>).
3. Run **2 · Build Loop** with `build_target` = `device`, tick `device_build_ack`, leave `signing_secrets` at
   `loop-browser-build`.

Step by step, and what the workflow does with them: [GITHUB-ACTIONS.md](GITHUB-ACTIONS.md#using-your-existing-loop-browser-build-secrets).
In short: fastlane match reads your certificate and profiles **read-only** (nothing is created, renewed or revoked),
the app gets the browser build's bundle IDs (`com.TEAMID.loopkit.Loop` and those below it) and App Group
(`group.com.TEAMID.loopkit.LoopGroup`), and every check below runs. The signed `Loop.ipa` is signed for the App Store,
so it installs only through TestFlight, and this project does not upload anything yet: after the checks the run shows
what was signed and deletes the `.ipa`, unless the repository is private and you tick `keep_ipa`.

Making the secrets for the first time is LoopWorkspace's setup (its `fastlane/testflight.md` and LoopDocs). Note that
creating an **App Store Connect API key** (for `FASTLANE_KEY_ID`, `FASTLANE_ISSUER_ID`, `FASTLANE_KEY`) needs the
**Account Holder or Admin** role in your Apple Developer team.

## Your own certificate and profiles

**What you need.**

- An Apple Developer Program membership and its **team ID** (10 characters, Apple Developer > Membership).
- A signing **certificate with its private key** as a `.p12` file, and its password (Apple Development, or Apple
  Distribution for Ad Hoc and App Store profiles).
- One **provisioning profile** per bundle ID, each listing that certificate. With `APP` = `com.<TEAM_ID>.loopkit.Loop`
  (your `MAIN_APP_BUNDLE_IDENTIFIER`, default `com.<TEAM_ID>.loopkit`, plus the `.Loop` Loop's project adds; the same
  IDs as LoopKit's browser build):

  | Target | Bundle ID | Capabilities its profile needs |
  |---|---|---|
  | Loop | `APP` | App Groups (`group.APPGroup`, that is `group.com.<TEAM_ID>.loopkit.LoopGroup`), HealthKit, Push Notifications, SiriKit, NFC Tag Reading, Time Sensitive Notifications |
  | Loop Intent Extension | `APP.Loop-Intent-Extension` | App Groups |
  | Loop Widget Extension | `APP.LoopWidgetExtension` | App Groups |
  | Loop Status Extension (`main` branch) | `APP.statuswidget` | App Groups |
  | WatchApp | `APP.LoopWatch` | none |
  | WatchApp Extension (`main` branch) | `APP.LoopWatch.watchkitextension` | HealthKit, SiriKit |

  Use **Development** or **Ad Hoc** profiles that list your iPhone's UDID to install the `.ipa` directly; an **App
  Store** profile (with an Apple Distribution certificate) is accepted and checked the same way, but its `.ipa` only
  installs through TestFlight (this project does not upload anything). You can register the IDs and
  capabilities in Apple Developer (Certificates, Identifiers & Profiles), or with LoopWorkspace's own GitHub workflows
  "Add Identifiers" and "Create Certificates", then download the profiles there.

**Put them in a folder outside this repository** (the build refuses one inside it, since this folder goes to Docker
and to build servers), readable only by you:

```sh
umask 077 && mkdir -p ~/loop-signing/profiles
cp ~/Downloads/Certificates.p12 ~/loop-signing/cert.p12
cp ~/Downloads/*.mobileprovision ~/loop-signing/profiles/       # file names do not matter
# in bash; typed, so the password stays out of the shell's history:
read -rs -p "p12 password: " pw && printf '%s\n' "$pw" > ~/loop-signing/cert.password && unset pw
chmod 600 ~/loop-signing/cert.p12 ~/loop-signing/cert.password
```

**Build** (Docker, as in [Build Loop](../README.md#build-loop-with-docker); the setup is the same):

```sh
BUILD_TARGET=device DEVICE_BUILD_ACK=1 SIGNING_DIR=~/loop-signing TEAM_ID=ABCDE12345 ./build-in-docker.sh
```

The same variables work with `./run-on-linux.sh` (without Docker) and `./build-on-server.sh user@server` (from a Mac);
for GitHub Actions see [docs/GITHUB-ACTIONS.md](GITHUB-ACTIONS.md#signed-builds-for-a-real-iphone).
`out/` then has `Loop.ipa`, `build.log` and `revision.txt`. Install the `.ipa` with Apple Configurator or Xcode's
Devices window on a Mac, or a tool such as `ideviceinstaller` on Linux.

## What a signed build does (either way)

**What happens.**

1. Before anything is downloaded: the opt-in, the warning, and the inputs (files present, `cert.p12` and
   `cert.password` mode 0600, at least one profile, `TEAM_ID` well-formed).
2. A Release build for `generic/platform=iOS` with signing turned off, through x86Sim's `xcodebuild` (`x86sim dev build`
   has no device mode for Xcode workspaces), with `DEVELOPMENT_TEAM` and `LOOP_DEVELOPMENT_TEAM` from your inputs and
   `MAIN_APP_BUNDLE_IDENTIFIER` written into the checkout's `LoopConfigOverride.xcconfig`, where LoopWorkspace puts it
   (on the command line it would drop Loop's `.Loop`).
3. `sign-loop.sh` matches every bundle in the app (the app, its extensions, the watch app and its extension) to the
   profile for its bundle ID (an exact ID before a wildcard), and checks, **before anything is signed**, that the
   profile is for `TEAM_ID`, lists the certificate in `cert.p12` (a development certificate for Development profiles,
   a distribution one for Ad Hoc and App Store profiles), has not expired, and allows **every entitlement**
   that target's entitlements file in Loop's source asks for (`Loop/Loop.entitlements` and the extensions' files). A
   failure names the target, the entitlement and the profile, for example:
   ```
   error: Loop (com.ABCDE12345.loopkit): entitlement com.apple.developer.healthkit (requested by Loop/Loop.entitlements) is not in profile "Loop Dev" (loop.mobileprovision); enable that capability for com.ABCDE12345.loopkit in Apple Developer and download the profile again
   ```
4. It signs inside-out with `rcodesign` (installed by x86Sim's setup): frameworks, then each extension and the watch
   app with its own profile embedded and its own entitlements, then the app. It packs `Loop.ipa`.
5. It unpacks the `.ipa` and, for every bundle, prints and checks the signature read back from the executable
   (identifier, team, the certificate from `cert.p12`, the entitlements) and the embedded profile, checks that every
   framework is signed, and runs `rcodesign verify`. If anything is off, no `.ipa` is kept. If all is well, it writes
   `out/signing-summary.md`: the certificate's name and end date, and per bundle its ID, profile, kind, expiry and the
   entitlements checked (no key, no password).

**How the secrets are handled.** The certificate and its password are files, never command-line arguments (rcodesign
gets `--p12-password-file`, openssl `-passin file:`), never printed, and never a Docker container variable (which
`docker inspect` would show): Docker mounts `SIGNING_DIR` read-only at `/run/signing`, and the container copies it into
a private temporary folder if its user may not read the files. `build-on-server.sh` copies the folder to the server's
`~/.loop-linux-signing` (0700) for the run and deletes it afterwards, also after a failure. `.gitignore` and
`.dockerignore` exclude `*.p12`, `*.p8`, `*.mobileprovision`, `cert.password`, `*.ipa` and folders named `signing`,
`loop-signing` or `.loop-linux-signing`; and `build-in-docker.sh`, `build-on-server.sh` and `get-xcode.sh --docker`
refuse to start while any such file or folder is inside this project's folder (outside `out/`), since that folder is
copied into the Docker image and to build servers. `TEAM_ID` and the bundle ID are not secret: they are in every signed
app.

**Loop's unit tests and device builds.** With `LOOP_TESTS=1`, Loop's tests must pass before a device build is made
(`SKIP_LOOP_TESTS=1` skips them, and the output and `out/loop-tests.txt` say so). This gate is **off by default**,
because the tests need a simulated iPhone that a build-only container does not have, and they have not yet been run
with x86Sim: see [Loop's unit tests](HOW-IT-WORKS.md#loops-unit-tests-optional). Every device build says in its output and in
`out/loop-tests.txt` whether the tests ran.

| Variable | Default | |
|---|---|---|
| `BUILD_TARGET` | `simulator` | `device` for a signed `Loop.ipa` |
| `DEVICE_BUILD_ACK` | (none) | must be `1` for a device build |
| `SIGNING_DIR` | (none) | the folder above |
| `TEAM_ID` | (none) | your Apple team ID |
| `MAIN_APP_BUNDLE_IDENTIFIER` | `com.$TEAM_ID.loopkit` | as in `LoopConfigOverride.xcconfig`; Loop adds `.Loop`, so the app is `com.$TEAM_ID.loopkit.Loop` |

**App Store Connect API key: only to read.** On GitHub Actions, your browser build's API key lets fastlane match read
your existing certificate and profiles ([above](#using-your-existing-loop-browser-build-secrets)). Nothing here
registers identifiers or makes certificates or profiles: x86Sim's automatic provisioning (`ASC_KEY_ID`,
`ASC_ISSUER_ID`) is only for xtool projects, and it does not enable HealthKit, SiriKit, NFC or time-sensitive
notifications, or assign an app group to several bundle IDs, all of which Loop needs. Make them once with
LoopWorkspace's workflows or in Apple Developer. Details: [docs/SIGNING-DESIGN.md](SIGNING-DESIGN.md).

**What is tested.** `tests/signing-flow.sh` (on a Mac, with a throwaway self-signed certificate, synthetic profiles,
Loop's real entitlements files and stand-ins for x86sim, rcodesign, docker, ssh and rsync) covers the opt-in, the
input checks, profile matching, the entitlement checks, the signing order, the checks after signing, the Docker, server
and GitHub Actions plumbing, and that the password never shows up in output or arguments. `tests/match-flow.sh` (on
Linux or a Mac, fake secrets, stand-ins for fastlane, gh and openssl) covers the browser-build secrets: missing ones
named, the signing folder's layout and permissions, its deletion, App Store profiles with a distribution certificate
through all the checks, and that no secret shows up in output or arguments. **Not yet tested**: a real Release device
build of Loop with x86Sim, real `rcodesign` signing, Apple-issued profiles, a real fastlane match run (on Linux, against
your Match-Secrets), installing on an iPhone, and the Docker and GitHub Actions runs themselves. Treat the first `.ipa`
you make with extra care.
