# Signed device builds: research and design

How this project makes a signed `Loop.ipa` for real iPhones (`BUILD_TARGET=device`), and why it is built this way.
Read-only research, 2026-12-17, from x86sim/x86sim at `4a318b2d`, LoopKit/LoopWorkspace `dev` at `b5bcc626` (Loop
submodule `85558f84`) and `main` (Loop `813f07cb`), and indygreg/apple-platform-rs (rcodesign) `main`. Paths below are
in those repositories.

> **Not validated by Apple or LoopKit.** A device build of Loop made here uses swift.org's Swift compiler with
> x86Sim's changes and Linux stand-ins for Xcode's tools. Loop doses insulin. Test such a build before relying on it.
> This is not medical advice.

## 1. What x86Sim offers

**Device builds of Xcode projects.** `x86sim dev build` builds an Xcode project or workspace with Apple's open-source
Swift Build behind x86Sim's `xcodebuild` stand-in (`docs/BUILDING-APPS.md`, table "What a project can be"; `--release`
picks the Release configuration). The build function has a device mode:
`tools/launcher/core/src/dev/build/xcode.rs` `build()` uses the destination `generic/platform=iOS` (no " Simulator") and
adds `CODE_SIGNING_ALLOWED=NO` (`build_args()`): "an unsigned device build". But no `x86sim dev` command reaches that
mode for an Xcode project:

- `x86sim dev build --release` is a Release build **for the simulator** (`dev/mod.rs` `build()` passes `device=false`).
- `dev/mod.rs` `device_build()` (device mode) is called only for React Native / Expo (`dev/device/mod.rs` `main()`,
  `kind.is_js()`), and for Flutter there is `x86sim dev flutter build`.
- `x86sim dev device` otherwise runs `xtool dev build` (`dev/device/mod.rs` `Device::build()`): xtool projects only.

So this project runs the same xcodebuild call x86Sim's device mode would, itself:
`x86sim tool xcodebuild -workspace … -scheme LoopWorkspace -configuration Release -destination generic/platform=iOS
-derivedDataPath … CODE_SIGNING_ALLOWED=NO build`. The stand-in prints `product: <path>` for what it built
(`xcode.rs` reads those lines).

**Signing.** x86Sim signs with [rcodesign](https://github.com/indygreg/apple-platform-rs/tree/main/apple-codesign)
(apple-codesign), which `x86sim dev setup` installs into `~/.local/bin` (`dev/mod.rs` `env()`;
`dev/ship/sign.rs` `rcodesign()`):

- `dev/ship/sign.rs` `sign_app()` signs **inside-out**: each `Frameworks/*.framework`, each `PlugIns/*.appex` with its
  own entitlements, then the app, "so its seal covers signed nested code". `sign_dev()` does the same with one
  `<bundle id>.mobileprovision` per bundle, copies it to `embedded.mobileprovision`, and signs each bundle with the
  **profile's** `Entitlements` dictionary (`--entitlements-xml-file`) and `--team-name` (the profile's team).
- `install_all()` (App Store signing) builds the signed entitlements from the profile (`application-identifier`,
  team, `beta-reports-active`, `keychain-access-groups`), `get-task-allow` false, and takes `aps-environment` from the
  profile ("push takes the profile's environment (as Xcode signs)", `capability_entitlements()`).
- `check_named_profile()` / `check_profile_team()`: a profile must match the bundle id (exactly or by a `*` wildcard),
  list the signing certificate in `DeveloperCertificates`, and be in the expected team.
- `crypto.rs` `profile_payload()` takes the XML plist out of the profile's CMS envelope **without** checking Apple's
  signature.
- `stamp.rs` `bundles()` = the app plus `PlugIns/*.appex` only: **no `Watch/*.app`**. `given()` ("an identity and
  profile made elsewhere", `ASC_SIGNING_KEY` / `ASC_SIGNING_CERT` / `ASC_PROFILE`) refuses apps with extensions: "The
  app only: extensions would need profiles too".
- The `codesign` Swift Build calls is sweetpad's (`dev/shims.rs` `codesign()`; sweetpad is the pinned third-party
  Swift Build CLI, `dev/setup/swiftbuild.rs`). x86Sim's own `build/linux-bin/codesign` is ad-hoc only ("only ad-hoc
  (-s -)"). How sweetpad's codesign and provisioning answer real identities is not documented
  (`X86SIM_PROVISIONING_LOG` etc. in BUILDING-APPS.md only log or pass them through). `xcodebuild -exportArchive`
  goes to sweetpad too (`dev/xcodebuild/archive.rs` `export()`).

**App Store Connect API key (`ASC_*`).** `x86sim dev ship` is "an xtool project's App Store .ipa" (`dev/ship/mod.rs`).
With `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_PATH` it makes the Apple Distribution certificate, registers bundle ids and
enables the capabilities the app's `ASC_ENTITLEMENTS_PATH` requests: push, Sign in with Apple, Associated Domains, and
`APP_GROUPS` for `APP_GROUPS=` (`dev/ship/asc.rs` `ensure_requested_capabilities()`, `ensure_app_groups()`).
`provision-dev` makes `IOS_APP_DEVELOPMENT` profiles. "Restricted entitlements (`com.apple.developer.*`) need an
embedded profile" (BUILDING-APPS.md, ship-mac). Apple's terms notice: anything signed or uploaded from Linux is
outside the Xcode and Apple SDKs Agreement; `X86SIM_SHIP_ACCEPT_RISK=1` accepts that for `ship` (BUILDING-APPS.md,
"Real devices and publishing").

**rcodesign** (`apple-codesign/src/cli/mod.rs`, `certificate_source.rs`): `sign --p12-file F --p12-password-file F`
(the password file's first line; never on the command line), `--entitlements-xml-file`, `--team-name`, `--shallow`
(do not traverse nested bundles: "Always be sure to sign nested entities before their parents"),
`--timestamp-url none`. `verify` checks a signature; `print-signature-info` shows the code directory (identifier, team),
the entitlements and the CMS certificates (`reader.rs`).

## 2. How LoopKit signs Loop in its own CI

`fastlane/Fastfile` and `.github/workflows/build_loop.yml` (LoopWorkspace):

- Runs on a macOS runner with Xcode (`runs-on: xcode-27`, `xcode-select … Xcode_27.1`).
- Secrets: `TEAMID`, `FASTLANE_KEY_ID`, `FASTLANE_ISSUER_ID`, `FASTLANE_KEY` (App Store Connect API key), `GH_PAT`,
  `MATCH_PASSWORD`. Certificates and profiles live encrypted in a private `Match-Secrets` repository (fastlane match,
  `type: "appstore"`); the workflow refuses a public `Match-Secrets`.
- Lane `identifiers` registers the bundle ids and capabilities: `com.TEAMID.loopkit.Loop` (APP_GROUPS, HEALTHKIT,
  PUSH_NOTIFICATIONS, SIRIKIT, NFC_TAG_READING), `….Loop-Intent-Extension`, `….statuswidget`,
  `….LoopWidgetExtension` (APP_GROUPS), `….LoopWatch` (none), `….LoopWatch.watchkitextension` (HEALTHKIT, SIRIKIT).
- Lane `build_loop`: `update_project_team`, `match` for those six ids, `update_code_signing_settings` per target
  (manual signing, "iPhone Distribution", the match profile), then `gym` (`configuration: "Release"`,
  `destination: 'generic/platform=iOS'`, `export_method: "app-store"`, `Loop.ipa`). The `.ipa` goes to TestFlight.

Bundle ids and entitlements in Loop's project (`Loop.xcodeproj/project.pbxproj`, `Loop.xcconfig`):
`MAIN_APP_BUNDLE_IDENTIFIER = com.${DEVELOPMENT_TEAM}.loopkit` in `Loop.xcconfig`, and the project-level build
configurations (based on `Loop.xcconfig`) add to it: `MAIN_APP_BUNDLE_IDENTIFIER = "$(inherited).Loop"` (Loop
`85558f84`, `project.pbxproj` lines 4706, 4817, 5236). So every target sees **MAIN = `com.TEAMID.loopkit.Loop`**, and
`APP_GROUP_IDENTIFIER = "group.$(MAIN_APP_BUNDLE_IDENTIFIER)Group"` is `group.com.TEAMID.loopkit.LoopGroup`: the IDs
LoopKit's Fastfile registers and LoopWorkspace's `fastlane/testflight.md` ("Create App Group") has users set up. A value
given on xcodebuild's **command line** would replace that `$(inherited).Loop` (command-line settings override all
levels), so device builds here write `MAIN_APP_BUNDLE_IDENTIFIER` into `LoopConfigOverride.xcconfig` instead (section 6).
Signing `Automatic`, `CODE_SIGN_IDENTITY = "Apple Development"`, team `$(LOOP_DEVELOPMENT_TEAM)` (empty unless set in
`LoopConfigOverride.xcconfig`).

| Target | Bundle id (MAIN = the effective `MAIN_APP_BUNDLE_IDENTIFIER`, see above) | `CODE_SIGN_ENTITLEMENTS` | Branches |
|---|---|---|---|
| Loop | MAIN | `$(LOOP_ENTITLEMENTS)` = `Loop/Loop.entitlements` | dev, main |
| Loop Intent Extension | MAIN`.Loop-Intent-Extension` | `Loop Intent Extension/Loop Intent Extension.entitlements` | dev, main |
| Loop Widget Extension | MAIN`.LoopWidgetExtension` | `Loop Widget Extension/Bootstrap/LoopWidgetExtension.entitlements` | dev, main |
| Loop Status Extension | MAIN`.statuswidget` | `Loop Status Extension/Loop Status Extension.entitlements` | main only |
| WatchApp | MAIN`.LoopWatch` | none | dev, main |
| WatchApp Extension | MAIN`.LoopWatch.watchkitextension` | `WatchApp Extension/WatchApp Extension.entitlements` | main only (dev: one watch target; the file is unused) |

`Loop/Loop.entitlements` (dev): `aps-environment` (development), `com.apple.developer.healthkit`,
`…healthkit.access` (empty array), `…healthkit.background-delivery`, `com.apple.developer.nfc.readersession.formats`
(TAG), `com.apple.developer.siri`, `com.apple.developer.usernotifications.time-sensitive`,
`com.apple.security.application-groups` (`$(APP_GROUP_IDENTIFIER)`). The extensions request only the app group;
`WatchApp Extension.entitlements` requests HealthKit and Siri.

## 3. Design

```
build-loop.sh (BUILD_TARGET=device, DEVICE_BUILD_ACK=1)
  device-build.sh: opt-in, warning, input checks (before the clone)
  LoopConfigOverride.xcconfig: MAIN_APP_BUNDLE_IDENTIFIER (Loop adds .Loop)
  x86sim tool xcodebuild … -configuration Release -destination generic/platform=iOS CODE_SIGNING_ALLOWED=NO build
      DEVELOPMENT_TEAM, LOOP_DEVELOPMENT_TEAM = the signing inputs
  sign-loop.sh Loop.app out/Loop.ipa
      tools/loop-signing.py plan     bundles -> profiles -> entitlements; all checks; nothing signed on failure
      rcodesign sign --shallow …     frameworks, then extensions, watch app, app (inside-out), profiles embedded
      zip Payload -> Loop.ipa
      tools/loop-signing.py verify   every bundle in the .ipa: signature, entitlements, profile, certificate
```

**Why not x86Sim's own signing.** `sign_dev()` signs with each profile's full entitlement list rather than what the
project asks for, and neither it nor `sign_app()` / `given()` handles `Watch/*.app`; `ship` is for xtool projects; and
the Swift Build path (`codesign` and provisioning through sweetpad) is undocumented for real identities. The project
signs the unsigned device build the way Xcode's manual signing does, with the same tool x86Sim uses (rcodesign).

**Inputs** (`SIGNING_DIR`, never on a command line, never printed, never a container variable):

```
SIGNING_DIR/cert.p12                    certificate + private key (mode 0600)
SIGNING_DIR/cert.password               its password, one line (mode 0600)
SIGNING_DIR/profiles/*.mobileprovision  one profile per bundle id (file names do not matter)
TEAM_ID                                 10 characters; not secret (it is in every signed app)
MAIN_APP_BUNDLE_IDENTIFIER              default com.$TEAM_ID.loopkit, as Loop.xcconfig; the app is then
                                        com.$TEAM_ID.loopkit.Loop (section 2)
```

**Matching and checks (before anything is signed).** For each bundle in the built app (app, `PlugIns/*.appex`,
`Watch/*.app` and its `PlugIns/*.appex`) the bundle id from its `Info.plist` picks the profile whose
`application-identifier` matches it (exact before wildcard). Then:

- the profile's `TeamIdentifier` and the team prefix of its `application-identifier` must be `TEAM_ID`;
- it must list the certificate of `cert.p12` in `DeveloperCertificates`, and not be expired;
- the certificate's kind, when its common name says it (`Apple Development` / `iPhone Developer`, `Apple Distribution`
  / `iPhone Distribution`), must fit the profile's: Development profiles with a development certificate, Ad Hoc, App
  Store and Enterprise ones with a distribution certificate. Both kinds are accepted, with all the other checks;
- the app's bundle id must be `MAIN_APP_BUNDLE_IDENTIFIER` + `.Loop` (an xcconfig value, as in LoopKit's builds) or
  `MAIN_APP_BUNDLE_IDENTIFIER` itself (a command-line value); the other bundle ids must start with the app's and be one
  of the table above; its entitlements file is
  read from the Loop checkout, `$(APP_GROUP_IDENTIFIER)`, `$(MAIN_APP_BUNDLE_IDENTIFIER)`, `$(PRODUCT_BUNDLE_IDENTIFIER)`,
  `$(TeamIdentifierPrefix)`, `$(AppIdentifierPrefix)` and `$(DEVELOPMENT_TEAM)` filled in (an unknown `$(…)` fails);
- **every requested entitlement must be allowed by the profile**: the key present; `true` granted for a `true`; each
  string or array item equal to, or matched by a `*` pattern of, the profile's value. `aps-environment` takes the
  profile's value, as Xcode does. Failures name the target, bundle id, entitlement and profile, all at once.

Signed entitlements = the requested ones + `application-identifier`, `com.apple.developer.team-identifier`,
`get-task-allow` (the profile's) and `beta-reports-active` (if the profile has it), as Xcode writes them. The kind of
profile is printed: Development / Ad Hoc (installs on the devices it lists), App Store (TestFlight only), Enterprise.

**After signing.** `verify` unpacks the `.ipa` and, for every bundle, reads the signature from the Mach-O itself
(code directory identifier and team, entitlements blob, CMS blob), compares the entitlements with the plan and
`embedded.mobileprovision` with the chosen profile, and checks with `openssl` that the CMS signature carries the
`cert.p12` certificate (an ad-hoc signature fails). Every framework and dylib must be signed. Then `rcodesign verify`
on each executable. The `.ipa` is deleted when a check fails. Only when all checks pass, `sign-loop.sh` writes
`signing-summary.md` next to it (`loop-signing.py plan` makes it): the certificate's common name and end date, the team,
and per bundle its id, profile name, kind, expiry and the entitlements checked. No key, no password.

**Opt-in and warnings.** `BUILD_TARGET=simulator` stays the default and unchanged. `BUILD_TARGET=device` stops unless
`DEVICE_BUILD_ACK=1` (GitHub Actions: an input that must be ticked), and prints the warning above at the start and the
end (lines starting `!! `, so the Docker progress filter shows them).

**Docker.** `SIGNING_DIR` is bind-mounted read-only at `/run/signing`; only that path, `TEAM_ID`,
`MAIN_APP_BUNDLE_IDENTIFIER`, `BUILD_TARGET` and `DEVICE_BUILD_ACK` are container variables. The container's user may
have another uid than the files' owner (on GitHub's runners it does); then `device_readable_copy` (`device-build.sh`,
called by `build-loop.sh` and `sign-loop.sh` before the input checks) copies them with the image's passwordless `sudo`
into a 0700 temporary folder owned by that user, removed at exit. `SIGNING_DIR` inside this project's folder is refused (it
would go into the Docker build context and to a server with `build-on-server.sh`); `.dockerignore` and `.gitignore`
also exclude `*.p12`, `*.p8`, `*.mobileprovision`, `cert.password`, `*.ipa` and `signing`-named folders, the Dockerfile
copies only the scripts and `tools/`, and `build-in-docker.sh`, `build-on-server.sh` and `get-xcode.sh --docker` refuse
to start while such files are in the project folder (`safety.sh`, `check_no_signing_files`).

**Loop's tests.** With `LOOP_TESTS=1`, `build-loop.sh` runs Loop's unit tests in a simulated iPhone before the device
build, and makes no device build when they fail; `SKIP_LOOP_TESTS=1` skips them and says so. This gate is off by
default (`DEVICE_TESTS_DEFAULT=0` in `build-loop.sh`): x86Sim runs tests only in a booted phone, which build-only
containers do not have, and Loop's tests have not been run with x86Sim yet. Every device build records in
`out/loop-tests.txt` and the GitHub summary whether they ran.

**build-on-server.sh** copies `SIGNING_DIR` to `~/.loop-linux-signing` on the server (0700/0600, over SSH) for the
run and deletes it afterwards, also on failure.

**GitHub Actions.** Two sources for the signing files (input `signing_secrets`): the Loop browser-build secrets with
fastlane match (`loop-browser-build`, the default; section 6), or the secrets `SIGNING_P12_BASE64`,
`SIGNING_P12_PASSWORD`, `SIGNING_PROFILES_TAR_BASE64`, `TEAM_ID` (`signing-files`). Either way they exist only in the
build job, in a 0700 folder under `$RUNNER_TEMP` (files 0600), masked, removed in an `always()` step, never uploaded.
The signed `Loop.ipa` is deleted after the checks unless the repository is private and the input `keep_ipa` is ticked
(section 6). Artifacts of a public repository can be downloaded by anyone with read access, which is everyone:
the workflow warns at the start, the run summary says so, the artifact's name ends in `-PUBLIC-anyone-can-download`,
and the docs recommend a private repository for device builds. The workflow has no `pull_request` trigger. A secret holds at most 48 KB, so
the profiles' tar may be compressed (`tar -xf` detects gzip or xz; xz shrinks six profiles well, as they share Apple's
certificate chain).

## 4. App Store Connect API key: no provisioning here

The key is used only read-only, by fastlane match, to fetch what LoopWorkspace's workflows already made (section 6).
Nothing here registers identifiers or creates certificates or profiles. x86Sim's automatic provisioning does not fit
Loop cleanly:

- it is wired to xtool projects (`ship`, `device`), not to an Xcode workspace (section 1);
- it enables only push, Sign in with Apple, Associated Domains and the App Groups capability (`asc.rs`); Loop also needs
  HealthKit, SiriKit, NFC tag reading and time-sensitive notifications, and an app group identifier registered and
  assigned to three or four bundle ids, which x86Sim does not do;
- its profiles are App Store ones (TestFlight) or Development ones that need the phone registered (`provision-dev`).

LoopKit's own route already provisions all of this with the same kind of key: the LoopWorkspace workflows "Add
Identifiers" and "Create Certificates" (fastlane `identifiers` and `certs`). Users can create the profiles there or in
the Apple Developer portal and give them to this build as files. That keeps the API key out of this project.

## 5. What is tested and what is not

Tested here (macOS, no Docker, no Apple credentials; `tests/signing-flow.sh`, 47 checks, all passing; for section 6
`tests/match-flow.sh`, see there): the opt-in, the
input checks, profile matching (exact and wildcard), entitlement checks with Loop's real entitlements files (LoopKit/Loop
`813f07cb`), wrong team, missing or foreign certificate, expiry, wrong password, the whole `build-loop.sh` device path
with an x86sim stand-in, the order and arguments of the rcodesign calls (a stand-in that signs ad hoc with macOS
`codesign`), `.ipa` packing, reading signatures and embedded profiles back from Mach-O files (the ad hoc signature is
rightly rejected), the certificate check on a CMS signature that carries the certificate, the Docker mount and container
variables (docker stand-in), the server copy and its deletion also after a failure (ssh and rsync stand-ins), the
workflow's decode step (run from the YAML), and that the password and the private key never appear in output, arguments
or container variables. Throwaway self-signed certificate and self-signed CMS profiles, deleted afterwards. The
profiles are not Apple-signed; the scripts never check Apple's signature (as x86Sim's `profile_payload()`), so this
does not change what is tested.

Not tested: the Release device build of Loop with x86Sim (watchOS device SDK, Swift Build without signing), real
rcodesign signing with a p12, the CMS certificate check against a real signature, `rcodesign verify`, Apple-issued
profiles, installing the `.ipa` on an iPhone, the Docker and GitHub Actions runs.

## 6. Drop-in phase 1: the Loop browser-build secrets on GitHub Actions

Goal: a user who already builds Loop with LoopKit's browser build (GitHub Actions in a LoopWorkspace fork, TestFlight)
gets a signed build here with **nothing new**: the same six secrets, the same identifiers, the same App Group, the
same certificate and profiles. Read-only research, 2026-12-17, LoopKit/LoopWorkspace `dev` at `b5bcc626`, Loop
`85558f84`.

### What LoopWorkspace does

- **Secrets** (`fastlane/testflight.md`, "Save 6 Secrets"; `.github/workflows/build_loop.yml`, job `build`, `env:`;
  `.github/workflows/validate_secrets.yml`): `TEAMID`, `FASTLANE_KEY_ID`, `FASTLANE_ISSUER_ID`, `FASTLANE_KEY` (an App
  Store Connect API key, the text of its `.p8` file), `GH_PAT` (a GitHub token with the `repo` scope, `workflow` too),
  `MATCH_PASSWORD`. `testflight.md` has the key made with "Admin" access; `validate_secrets.yml` checks `TEAMID`'s
  length and characters and that the key ID, issuer ID and key are well-formed.
- **Match-Secrets** (`fastlane/Matchfile`: `git_url("https://github.com/#{GITHUB_REPOSITORY_OWNER}/Match-Secrets.git")`,
  `storage_mode("git")`, `type("appstore")`): a private repository under the fork's owner. `build_loop.yml`, step
  "Validate Match-Secrets", creates it if missing (`gh repo create … --private`) and refuses a public one.
- **match** (`fastlane/Fastfile`): lane `build_loop` calls `app_store_connect_api_key(key_id: FASTLANE_KEY_ID,
  issuer_id: FASTLANE_ISSUER_ID, key_content: FASTLANE_KEY)`, then `match(type: "appstore", git_basic_authorization:
  Base64.strict_encode64("#{GITHUB_REPOSITORY_OWNER}:#{GH_PAT}"), app_identifier: [...])` with six IDs:
  `com.#{TEAMID}.loopkit.Loop` and `.statuswidget`, `.LoopWatch.watchkitextension`, `.LoopWatch`,
  `.Loop-Intent-Extension`, `.LoopWidgetExtension` below it. Lane `certs` makes them (`MATCH_READONLY` false), lane
  `identifiers` registers the IDs and capabilities, lane `validate_secrets` runs match with `MATCH_READONLY` true;
  `nuke_certs` and `check_and_renew_certificates` revoke and renew. `build_loop` then signs with "iPhone
  Distribution" (`update_code_signing_settings`) and `gym(export_method: "app-store")`.
- **fastlane version**: `Gemfile` `gem "fastlane", "2.240.1"`, the same in `Gemfile.lock`.
- **Identifiers and App Group**: section 2. `testflight.md`, "Create App Group": `group.com.TEAMID.loopkit.LoopGroup`.
  "Add Time Sensitive Capability" there is a manual step (the `identifiers` lane cannot add it); Loop's entitlements ask
  for it.
- **Links** seen in those files: LoopDocs `https://loopkit.github.io/loopdocs/browser/secrets/` (with the anchor
  `#create-a-free-github-organization`, `testflight.md`), `https://loopkit.github.io/loopdocs/browser/bb-errors/`
  (`build_loop.yml`, `testflight.md`), App Store Connect `https://appstoreconnect.apple.com/access/integrations/api`.

### Design

```
2 · Build Loop, build_target device + device_build_ack, signing_secrets loop-browser-build (the default)
  preflight: match-signing.sh check     the six secrets set, TEAMID and FASTLANE_KEY well-formed, masked; seconds
  build: Install fastlane (pinned)      gem install fastlane --version 2.240.1 into $RUNNER_TEMP/gems (no sudo)
         match-signing.sh fetch         gh: Match-Secrets must be private (GH_PAT as GH_TOKEN in the environment)
                                        fastlane loop_linux_signing (.github/match/Fastfile): match type appstore,
                                          readonly, the six IDs, api_key, output_path
                                        <id>.cer + <id>.p12 (the key) -> cert.p12 under a new random password
                                        (cert.password, openssl rand); *.mobileprovision -> profiles/
         build-in-docker.sh             as for any device build: sign-loop.sh, all checks (sections 3, 5)
         Remove the signing files       always(): $RUNNER_TEMP/signing and $RUNNER_TEMP/match
         Signed build summary           signing-summary.md to the log and the run summary; Loop.ipa deleted unless
                                        the repository is private and keep_ipa is ticked; nothing uploaded to Apple
```

- **Same secrets, same names**, as repository or organization secrets of this repository. Missing ones are named, each
  with what it is and where it comes from (the LoopDocs page above and `testflight.md`), in the first job, before the
  image and the build. `MAIN_APP_BUNDLE_IDENTIFIER` (a repository variable) must be unset or `com.TEAMID.loopkit`,
  since Match-Secrets has profiles only for the browser build's IDs.
- **Read-only.** `readonly: true`: match never creates, renews or revokes anything; when the certificate is expired or
  a profile is missing, the error says to run LoopWorkspace's "2. Add Identifiers" / "3. Create Certificates".
- **No secret on a command line.** LoopWorkspace hands `GH_PAT` to match as `git_basic_authorization`, which match's git
  storage passes to `git`; here the same header (`AUTHORIZATION: basic base64(owner:GH_PAT)`) reaches git as
  configuration in the environment (`GIT_CONFIG_COUNT`, `GIT_CONFIG_KEY_0=http.https://github.com/.extraheader`,
  `GIT_CONFIG_VALUE_0`), and `git_basic_authorization` is not used. The API key goes in by `key_content` from the
  environment, as LoopWorkspace does; `MATCH_PASSWORD` is read by match from the environment. openssl gets the new
  password as `file:`. Each secret, each line of the key, the header and the new password are masked
  (`::add-mask::`) before anything else runs. fastlane's `HOME` and `TMPDIR` are in `$RUNNER_TEMP/match`, deleted at
  the end of the step, also on failure.
- **Bundle IDs.** `build-loop.sh` writes `MAIN_APP_BUNDLE_IDENTIFIER = com.TEAMID.loopkit` into the checkout's
  `LoopConfigOverride.xcconfig` (a marked block, rewritten each run), as LoopWorkspace intends that file to be used;
  Loop's project then makes it `com.TEAMID.loopkit.Loop` (section 2). It used to be a command-line setting, which would
  have given `com.TEAMID.loopkit` and the App Group `group.com.TEAMID.loopkitGroup`, neither of which the browser build
  registers.
- **Distribution signing.** App Store profiles list no devices and carry `get-task-allow` false and
  `beta-reports-active`; `loop-signing.py` accepts them with an Apple Distribution certificate and keeps every check
  (team, bundle id, certificate in the profile, expiry, entitlements; `aps-environment` from the profile: production).
  Such an `.ipa` installs only through TestFlight; phase 1 uploads nothing.
- **No `.ipa` by default.** After the checks the summary shows what was signed; `Loop.ipa` is then deleted, unless the
  repository is private and `keep_ipa` is ticked. The artifact is named `…-device-logs-…` (`…-device-ipa-…` when kept).
  The upload step runs only if the step that decides this succeeded.

### Tested, and not

`tests/match-flow.sh` (64 checks, Linux or a Mac; fake secrets; stand-ins for `fastlane`, `gh`, `openssl`): every
missing secret named with the LoopDocs link, malformed `TEAMID` and `FASTLANE_KEY`, `MAIN_APP_BUNDLE_IDENTIFIER`;
the `SIGNING_DIR` layout and permissions (0700, 0600), `cert.p12` holding match's certificate and key under the new
password; fastlane's environment (the git header, the six IDs, read-only Fastfile, no `GH_PAT`); a public or unreadable
Match-Secrets; a failing match, a key that does not fit, and the key as PKCS#12; deletion of the work folder and of a
half-made `SIGNING_DIR`, and the workflow's clean-up step; App Store profiles with a distribution certificate through
`loop-signing.py` (the `.Loop` IDs and App Group, App Store entitlements, the summary, and refusals: expired, other
team, no Time Sensitive capability, certificate and profile kinds that do not fit, an app built without `.Loop`); the
workflow's `Loop.ipa` step and artifact names; the step conditions and the fastlane pin; and that no secret appears in
any output (except `::add-mask::` lines) or argument list. `tests/safeguards-flow.sh` and `tests/signing-flow.sh`
check the `LoopConfigOverride.xcconfig` block.

**Not tested** (no GitHub run, no fastlane, never with real credentials): fastlane 2.240.1 installing on GitHub's
Ubuntu runner; match on Linux (that it skips the macOS keychain, that `output_path` holds `<id>.cer`, `<id>.p12` and
the profiles as assumed, and the form of `<id>.p12`, read here as PEM, DER or PKCS#12 without a password); git
honouring the header from the environment against GitHub; the API key and Apple's side; Apple-issued App Store
profiles through `sign-loop.sh`; that x86Sim's xcodebuild reads `LoopConfigOverride.xcconfig` and yields the `.Loop`
IDs; the whole signed build on GitHub.
