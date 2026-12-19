# loop-linux-build

This builds the [Loop](https://github.com/LoopKit/Loop) iPhone app on a **Linux** computer, without a Mac. You get a
*simulator build*: a copy of Loop that runs in Apple's iPhone simulator on a Mac. A signed build for a real iPhone is an
advanced option ([docs/SIGNING.md](docs/SIGNING.md)).

## Please read first

- **Not for dosing.** A simulator build is not a way to run Loop for real diabetes management. Do not use it to dose
  insulin.
- **Untested toolchain.** This Loop is built with tools that neither Apple nor LoopKit has validated. Test it before
  you rely on it.
- **Not medical advice.** Talk to your care team about any change to your therapy.
- **Work in progress.** It works on the setups we tested: [what is verified](docs/HOW-IT-WORKS.md#what-is-verified).

## What you need

- A **Linux computer with Docker**. The build runs in a container. The container has full access to the computer
  (`--privileged`), so use a computer where you are fine with that ([why](docs/DOCKER.md#privileged)).
- About **60 GB** of free disk space.
- **Xcode**, Apple's developer tool, for its iOS files. One copy is enough: `Xcode.xip` or `Xcode.app`. Getting it:
  [docs/XCODE.md](docs/XCODE.md). Read Apple's terms there first.
- A **Mac**, to see the app in Apple's **Simulator** (it comes with Xcode).

## Build Loop with Docker

1. On the Linux computer, put Xcode where the build looks: `Xcode.xip` in `~/Downloads`, or `Xcode.app` in `~/xcode/`.
2. Run this one command. It asks no questions:
   ```sh
   curl -fsSL https://raw.githubusercontent.com/dabear/loop-linux-build/main/get.sh | bash
   ```
3. Wait. The first time takes about 35 minutes. Later runs take a few minutes.
4. The result is `~/loop-linux-build/out/Loop.app.tar.gz`: Loop, built for the simulator.
5. On a Mac with Xcode, get this repository (`git clone https://github.com/dabear/loop-linux-build.git`) and copy
   `Loop.app.tar.gz` into it. Then run:
   ```sh
   ./run-in-apple-simulator.sh Loop.app.tar.gz
   ```
   It opens a fresh virtual iPhone in Apple's Simulator and starts Loop. The phone is **erased** each time.

Optional: `LOOP_WORKSPACE` is the Git address of the Loop source. `LOOP_BRANCH` is the branch to build (default `dev`).
Example: `curl -fsSL https://raw.githubusercontent.com/dabear/loop-linux-build/main/get.sh | LOOP_BRANCH=main bash`.

More: [docs/DOCKER.md](docs/DOCKER.md).

## Build on GitHub

No Linux computer? Two GitHub Actions do it for you:

1. **1 · Get Xcode (one time)** puts Xcode in your repository's cache. No Apple ID needed: by default it takes the
   Xcode installed on GitHub's macOS runner.
2. **2 · Build Loop** builds Loop from it and gives you `Loop.app.tar.gz` to download.

Read the license notes first: [docs/GITHUB-ACTIONS.md](docs/GITHUB-ACTIONS.md).

## If something goes wrong

- **"Xcode was not found":** put `Xcode.xip` or `Xcode.app` where step 1 says, and run again.
- **"your user may not use Docker":** run `sudo usermod -aG docker $USER`, log out and in, and run again.
- **"Docker is not running":** start it, for example `sudo systemctl start docker`.
- **Downloads crawl:** try without a VPN.
- **A run fails after an update:** run `docker volume rm loop-linux-home` and run again.

Logs: `~/loop-linux-build/out/container.log` and `out/build.log`. More: [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md).

## More documentation

- [Other ways to build](docs/OTHER-WAYS.md): Mac with a Linux VM, a server, Linux without Docker
- [Docker build in detail](docs/DOCKER.md): steps, `--privileged`, hardware
- [Signed builds for a real iPhone](docs/SIGNING.md): advanced
- [Getting Xcode](docs/XCODE.md): the one-off download and Apple's terms
- [Build with GitHub Actions](docs/GITHUB-ACTIONS.md)
- [Reference](docs/REFERENCE.md): settings, scripts, files
- [How it works](docs/HOW-IT-WORKS.md): safety note, tests, what is verified
- [Troubleshooting](docs/TROUBLESHOOTING.md) and [known build risks](docs/BLOCKERS.md)
- [Pinned versions](docs/VERSIONS.md) (and [their mirror](docs/VERSIONS.md#the-mirror), used if an upstream download fails), [download safety](docs/PROVENANCE.md), [signing design](docs/SIGNING-DESIGN.md)

## Apple's terms and licenses

- Apple's Xcode license allows its software only on **Apple-branded computers**. Using the iOS files on Linux is
  outside those terms. Read the license and decide for yourself. This is not legal advice.
- Apple's software is never included here. This repository has no license file yet. x86Sim and Darling are GPL-3.0;
  Loop is MIT.

Full text: [docs/HOW-IT-WORKS.md](docs/HOW-IT-WORKS.md#licenses-and-apples-terms).
