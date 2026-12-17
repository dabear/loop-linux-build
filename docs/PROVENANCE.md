# Provenance check: arm64sim-0.16.0.5-aarch64.AppImage

Checked 2026-12-17, read-only, using only `gh api` and `gh release download` (just SHA256SUMS). I did not download or
run the AppImage itself. Supporting dumps in this directory: `cmp.json` / `commits.tsv` / `files.tsv` / `added.txt`
(fork vs x86Sim), `dcmp.json` and `x1..x4.json` (Darling forks), `runs.tsv`, `release.yml`, `build.yml`, `ci.yml`, `ci.sh`.

## Verdict: **OK to keep running in a throwaway VM**, with the caveats below

I found nothing malicious and no change outside arm64 support plus renaming. The release was built and uploaded by
GitHub Actions from the tagged commit. The fork is one person's work and is days old. Two things remain unverified:
the prebuilt Mach-O binaries committed to the repo, and the build components the release took from the Actions cache.

Caveats:
- Sign in with a **throwaway Apple ID**, not your real one. The upstream code handles the Apple ID password (SRP)
  locally, and the fork only changed a label there.
- **Self-update** now pulls from `arm64sim/arm64sim` releases (`update.rs` `REPO`). Every future release is a new
  trust decision about the same single account. Pin this version, or re-check before updating.

## 1. Ownership

| | |
|---|---|
| `arm64sim` org | Created 2026-12-15 03:50 UTC, 18 min before the repo. Not verified. No public members, no blog or email. |
| Org repos (7, all GitHub forks, all created Dec 15) | `arm64sim` (parent x86sim/x86sim), `darling`, `darling-xnu`, `darlingserver`, `darling-libkqueue`, `darling-dyld` (parents x86sim/*), `swift` |
| Who acts | All 68 fork commits, all 60 Actions runs and every tag push come from **`vintoware`** |
| `vintoware` | User account created 2023-08-09, 1 follower, 22 repos. Mostly arm64/Asahi Linux packaging forks (flatpaks, android-studio-aarch64, metal2vulkan, qemu vgpu). Fits "M1 Pro on Asahi" (their x86sim issue #261). |
| Upstream relationship | On 2026-12-10 `vintoware` asked for aarch64 support (x86sim issue #261). Maintainer `designgears` said it is not on the roadmap (no ARM hardware). `vintoware` has **10 commits merged upstream** via PRs #632–#653, merged by `designgears`. One of them is #635, the Xcode.xip signature change also in the fork. |
| Linked from x86Sim? | **No.** Code search for "arm64sim" in x86sim/x86sim finds 0 hits. The only mentions are in `vintoware`'s own PR descriptions ("passes on Arm64Sim's branch"). |
| Linked from Darling (darlinghq)? | **No.** The one code-search hit is a false positive (`offlineasm/arm64.rb`). No issues mention it. |

## 2. Git history

- It is a **real GitHub fork** of x86sim/x86sim (`fork: true`, `parent/source: x86sim/x86sim`) and shares its history.
- Comparing `x86sim:main...arm64sim:arm64sim`: merge base `54cce62b` (2026-12-16, an upstream commit authored by
  vintoware). The fork is **68 commits ahead** and 66 behind. It regularly merges x86Sim main (merges of 128, 26
  and 68 commits). 156 files changed.
- What the commits do: arm64 syscall numbers in the guest shims (`svc #0xffe9`), running natively instead of via
  the JIT/AOT (AOT turned off on arm64), 16 KB pages, mtlvk/Honeykrisp tweaks, an arm64 CPU-feature check in
  `setup.rs`, a native gdb stub and sampler (`native/gdbstub.rs`; it listens only on a **Unix socket**), arm64
  probe tests, a new `rsvg-convert` built with the `resvg` crate, a detachable hub window, a Wayland window fix,
  CI for `ubuntu-24.04-arm`, and the rename/icon.

Specific checks:

| Concern | Finding |
|---|---|
| New network endpoints / telemetry | **None.** Every added URL is github.com (tailwind, appimagetool, ipsw, apple-codesign, python-build-standalone, arm64sim forks), sh.rustup.rs (CI), 7-zip.org (build), shields.io (README badges), or 127.0.0.1 (tests). No telemetry or analytics code. |
| Apple ID / credentials | Only a label changed (`x86Sim` → `{NAME}` in the password tooltip). The SRP flow is untouched. |
| Signature / checksum verification | `account.rs verify_xip`: `openssl pkeyutl -verify -pkeyopt digest:sha1` became `-verifyrecover` + a byte-exact compare against DigestInfo prefix‖digest. That is the RFC 8017 §8.2.2 check, equally strict, and the chain check is unchanged. **The same change was merged upstream as x86sim PR #635.** The self-update still checks SHA256SUMS. Tailwind gets a correct per-arch sha256. |
| Downloads from non-Apple/non-GitHub hosts | None new. One new **fork-built** binary: the aarch64 `swift-frontend` from `arm64sim/swift` releases (dev tooling, sha256-pinned in `tools/dev/pins.toml`, but the pin comes from the same party). The aarch64 python-build-standalone hashes are also new. |
| sudo / pkexec / setuid | Nothing new in shipped code. `build/release/install-helper.sh` (the upstream pkexec helper for setuid Darling) is **byte-identical** to upstream (blob `f12ca912`). The fork's Darling `mldr` change **drops** capabilities (`CAP_DAC_OVERRIDE`, `CAP_DAC_READ_SEARCH`, `CAP_FOWNER`) for apps. `sudo` only appears in CI. |
| Obfuscated / minified blobs | `share/dist/hub_bg.wasm` and `hub.js` were rebuilt. CI job `web` (`build/web.sh --check`, the committed dist must equal the source build) **passed** on the tagged commit. |
| Prebuilt binaries in repo | **Yes, unverified.** The fork rebuilt 21 committed Mach-O files: `host/*/arm64*/{fseventsd,iosurfaced,metalhostd,openurl}`, `SimFramebuffer`, `libsimshim.dylib` ×4, a universal `host/simhost/simhost`, plus 5 `tests/arm64/*.sim`. The changes match the source edits (syscall numbers), but no CI job rebuilds and compares them. Upstream uses the same practice. |
| Dependencies | +49 crates.io packages, all from the resvg 0.51 tree, with lockfile checksums. Some names (`filtra*`, `polycool`) I couldn't confirm from memory. Worth a look on crates.io. |
| Darling submodule | `.gitmodules` now points at `arm64sim/darling`. That fork is 22 commits ahead of x86sim's pinned `631efc29` (13 files: mldr svc trampoline/seccomp, cap drop, TSD mask). Its sub-forks: xnu +15 (syscall emulation, kevent, `sigexc.c`), darlingserver +5, libkqueue +4, dyld +1 (16 lines). All are by vintoware, and none adds sockets, exec, curl or setuid. |

## 3. Release build

- v0.16.0.5 was published 2026-12-16 19:02 by **`github-actions[bot]`**. All 3 assets were uploaded by the bot.
  The tag `v0.16.0.5` → `21812f2a` (an `arm64sim` branch commit).
- Run **49877737740** (`release.yml`, event `push`, ref `v0.16.0.5`, sha `21812f2a`, success) built on the
  `ubuntu-24.04-arm` runner. The release job checks SHA256SUMS and creates a draft, then publishes it.
- The asset digest `sha256:0e6e8ce8f8e141a57132dab63714ca6301a76264f50aed6ddd45e4b13c42d295` equals the line in
  SHA256SUMS. **Check your local file against this hash.**
- Caveats:
  - **No artifact attestation** (`/attestations/sha256:0e6e…` → 404, and no attest step in the workflow), so
    `gh attestation verify` cannot work.
  - **Darling, mtlvk, lavapipe and dscbuilder came from the Actions cache.** Only the launcher and the AppImage
    were built in this run (~7 min). The cache keys are git-object hashes of each component's inputs (`ci.sh keys`).
    The Darling cache `darling-v1-aarch64-e1ac68…` was written 2026-12-15 11:43 on `refs/heads/arm64sim`, which
    fits the CI run on `52f28842`. Only this repo's workflows can write those caches. This is plausible, but a
    clean `fresh` build was not done.
  - The full `ci` run on the same commit was cancelled partway: hub-tests were cancelled, while core-tests, web,
    arm64jit-tests and both appimage builds succeeded.
  - All 6 releases are bot-published. v0.16.0 and v0.16.0.1 came from `workflow_dispatch` runs. All runs were
    started by vintoware.

## 4. x86Sim itself (brief)

Org repo created 2026-10-28 with 714 stars, mostly written by `designgears`. The same risk points apply: it
installs setuid Darling through a **pkexec helper** when user namespaces are unavailable. It **takes your Apple ID
password** (SRP to Apple, locally) to download Xcode. It commits **prebuilt Mach-O host binaries** that its CI
doesn't verify. It downloads ~8 GB from Apple. Judging only by file paths (I didn't read the files), the "telemetry" hits in its
code look like settings for third-party tools (dotnet, CocoaPods, dsc-builder), not phone-home code. I didn't audit it in depth.

## What would raise confidence

1. Confirm the local AppImage's sha256 = `0e6e8ce8…d295`.
2. Rebuild from tag `v0.16.0.5` with `fresh` (no cache), or run a `workflow_dispatch` with `fresh: true`, and diff
   against the release. Better still, the fork adds `actions/attest-build-provenance`.
3. Rebuild the committed Mach-O host binaries from source (`build/mac-build-*.sh` via `build/linux-bin/xcrun`) and
   compare with the committed blobs.
4. Look up the `filtra*` / `polycool` crates on crates.io (owner, age, downloads).
5. Get an acknowledgement from x86Sim's maintainer. They do merge vintoware's PRs, but they don't link the fork.
6. In the VM: use a throwaway Apple ID, pin the version (no self-update), and watch egress traffic. Expect only
   Apple, GitHub and localhost.
