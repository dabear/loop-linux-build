# The Docker build in detail

This is Option D, the primary path from the [README](../README.md#build-loop-with-docker). Everything runs in a container, so nothing is
installed on the computer and no `sudo` is needed. Your user must be able to run `docker`.

## The short version

1. On the Linux computer, put Xcode where the build looks: `Xcode.xip` in `~/Downloads`, or `Xcode.app` in `~/xcode/`.
2. Run this one command. It asks no questions:
   ```sh
   curl -fsSL https://raw.githubusercontent.com/dabear/loop-linux-build/main/get.sh | bash
   ```
   It uses the latest release of these scripts (a tagged version), not whatever changed on the main branch since.
3. Wait. The first time takes about 35 minutes (measured: 34 on a 4-core server, of which 13 build the Docker image
   from Ubuntu's pinned package snapshot). Later runs reuse all that and take a few minutes.
4. Find the result in `~/loop-linux-build/out/Loop.app.tar.gz`. That is Loop, built for the simulator. Next to it,
   `SAFETY-NOTICE.txt` repeats the short note every build prints at its start and end: this toolchain is not validated
   by Apple or LoopKit, so test the app before you rely on it; this is not medical advice.
5. On a Mac with Xcode, get this repository (`git clone https://github.com/dabear/loop-linux-build.git`) and copy
   `Loop.app.tar.gz` into it.
6. On the Mac, run `./run-in-apple-simulator.sh Loop.app.tar.gz`. It sets up a fresh virtual iPhone in Apple's
   Simulator, installs Loop and opens it. The phone is **erased** each time, so Loop starts clean
   ([details](#run-a-linux-build-in-apples-simulator)).

Two optional settings: `LOOP_WORKSPACE` is the Git address of the Loop source, and `LOOP_BRANCH` is the branch to
build (default `dev`). For example, to build the `main` branch:

```sh
curl -fsSL https://raw.githubusercontent.com/dabear/loop-linux-build/main/get.sh | LOOP_BRANCH=main bash
```

The old names `LOOP_REPO` and `LOOP_REF` still work. All settings: [Reference](REFERENCE.md#settings-you-can-change).

## If something goes wrong

- **It says Xcode was not found:** it stops before any big download and prints your choices. See step 1 above.
- **"your user may not use Docker":** run `sudo usermod -aG docker $USER`, log out and in again, and run it again.
  Note that this lets your user control the whole computer through Docker; on a shared computer ask its admin.
- **"Docker is not running":** start it, for example `sudo systemctl start docker`.
- **Downloads crawl:** Docker's network can be very slow behind a VPN. Try without the VPN.
- **A run fails after the scripts were updated:** run `docker volume rm loop-linux-home` and run it again. The setup
  then starts from scratch.

The logs are `~/loop-linux-build/out/container.log` and `out/build.log`. More cases and fixes:
[TROUBLESHOOTING.md](TROUBLESHOOTING.md).

## In detail

Xcode can come from any one of these:

- `Xcode.xip` in `~/Downloads` (downloaded with a free Apple ID from
  <https://developer.apple.com/download/all/?q=Xcode> in any browser);
- `Xcode.app` copied to `~/xcode/`;
- a copy from your Mac: add `XCODE_FROM=you@your-mac` to the command;
- a one-off download from Apple:
  `APPLE_ID=you@example.com ACCEPT_APPLE_TERMS=1 ./get-xcode.sh --docker`
  ([Get Xcode from Apple](XCODE.md#get-xcode-from-apple-one-off); read Apple's terms there first).

Without Xcode the script stops before any download and prints these choices.

What `get.sh` does: it clones this repository into `~/loop-linux-build` and runs `build-in-docker.sh`. That first
checks that Docker works for your user, the CPU type and the free disk space, and stops with what to do if something
is missing. Then it builds the image (Ubuntu 26.04 with the packages baked in; about 13 minutes the first time), runs
the setup and the Loop build in a container (the first run can take 30 minutes or more), and copies the results to
`~/loop-linux-build/out/`. Only progress lines are shown; the full log is `out/container.log`. If the build fails, the
script ends with an error and the last lines of the log; `out/build.log` has the build. Before building the image it
checks that no signing files are in the project folder ([why](SIGNING.md#signed-builds-for-a-real-iphone)).

`get.sh` checks out the latest release tag of this repository (it says which, and the commit). With no release tagged
yet it uses the main branch and says so. To choose: `LOOP_LINUX_BUILD_REF=v1.2.0` (a tag), `=main` (the newest
scripts) or a commit, for example `curl -fsSL …/get.sh | LOOP_LINUX_BUILD_REF=main bash`. It stops if you changed
files in `~/loop-linux-build`.

If Docker is installed but your user may not use it, the script says so: run `sudo usermod -aG docker $USER`, log out
and in again, and run it again. If Docker is not installed at all, `get.sh` sets up on the computer itself instead
([Option C](OTHER-WAYS.md#option-c-on-a-linux-computer-without-docker)).

<a id="privileged"></a>**`--privileged`, in plain words.** The container runs with `--privileged` because the simulator tool
uses user namespaces. A privileged container is not isolated from the computer: what runs in it can do anything root
can do on the computer (read and change any file, load kernel settings, reach every device), and it shares the
computer's network (`--network host`). In it run this project's scripts and what they download: x86Sim, Swift and
Loop's source, each pinned or checked where possible ([pinned versions](VERSIONS.md),
[provenance check](PROVENANCE.md)). Only Xcode is mounted into it (read-only), plus, for a device build, your
signing folder (read-only). So treat a build like installing software as root: use a computer you are comfortable
running it on, or a separate machine or VM. This applies to your main computer just as to a throwaway VM.

**Running it again** updates Loop's source and rebuilds. Downloads and the toolchain stay in the Docker volume
`loop-linux-home`, so later runs take minutes. To remove everything:
`docker rm -f loop-linux-build; docker volume rm loop-linux-home; docker rmi loop-linux-build`. If a run fails after
updating these scripts, removing the volume (`docker volume rm loop-linux-home`) starts the setup from scratch.

**In CI** (for example a GitHub-hosted Linux runner) run `XCODE_SRC=/path/to/Xcode.xip ./build-in-docker.sh`: it needs
no terminal, exits non-zero on failure, and leaves `out/Loop.app.tar.gz` and `out/container.log`. Such runners have
little free disk, so free space first; the script warns when there is less than about 60 GB. With
`LOOP_IMAGE=registry/name:tag` it uses a prebuilt image of this project instead of building one (pulled if needed);
GitHub Actions does that with the image it keeps in GitHub Container Registry. Such an image must come from the same
scripts as the checkout. Without `LOOP_IMAGE` nothing changes: the image is built here.

From a Mac, `./build-on-server.sh user@server` does the same on a Linux server and runs the result in the Mac's
Simulator in one go ([Option B](OTHER-WAYS.md#option-b-on-a-linux-server-with-docker-run-on-the-mac)).

**Other hardware needs** (these are for the native route; the Docker image is Ubuntu 26.04, so with Docker any Linux
distribution works):

| | Minimum |
|---|---|
| Linux | native route: Ubuntu 26.04+ or Fedora 41+ (xtool needs libimobiledevice 1.4.0; Ubuntu 24.04 and Debian 13 ship 1.3.0). Kernel 6.11+ recommended |
| CPU | x86-64 or arm64, 8 cores recommended |
| Memory | 16 GB for the machine or VM (8 GB minimum) |
| Disk | about 80 GB free native (iOS runtime 8 GB download and 24 GB unpacked, toolchain, Loop's source and build); about 60 GB with Docker |
| GPU | optional: without a Vulkan GPU the simulator draws on the CPU, which is slower |
| Xcode | one copy, as `Xcode.app` or `Xcode.xip`, to take the iOS SDK from |
| Network | about 15 GB of downloads the first time |

## Run a Linux build in Apple's Simulator

On a Mac with Xcode:

```sh
./run-in-apple-simulator.sh out/Loop.app.tar.gz     # or a Loop.app folder
```

It unpacks the app, creates an iPhone 17 Pro called "Loop Linux build" on the newest iOS runtime (or **erases** it if
it exists, so Loop starts on a clean phone), boots it, opens the Simulator window (DeviceHub in Xcode 27), installs
and launches the app, takes a screenshot (`out/apple-sim-screenshot.png`) and prints the app's log. If the install is
refused for the signature, it re-signs the app ad hoc and tries again. `ERASE=0` keeps the phone's data, `DEVICE=`
picks another name. Remove the phone with the `xcrun simctl delete` command it prints.
