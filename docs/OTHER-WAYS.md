# Other ways to build

Other ways to build Loop than the Linux computer with Docker in the [README](../README.md#build-loop-with-docker). The Docker way is in [DOCKER.md](DOCKER.md).

| You have | Run | What happens |
|---|---|---|
| A Mac with Xcode | `./run-in-lima.sh` | builds Loop in a Linux VM on the Mac, then runs it in the Mac's Simulator on an erased iPhone ([Option A](#option-a-on-a-mac-in-a-linux-vm)) |
| A Mac with Xcode, and a Linux server with Docker | `./build-on-server.sh user@server` | builds Loop on the server in Docker, brings the app back, runs it in the Mac's Simulator on a freshly erased iPhone ([Option B](#option-b-on-a-linux-server-with-docker-run-on-the-mac)) |
| A Linux computer without Docker | `curl -fsSL https://raw.githubusercontent.com/dabear/loop-linux-build/main/get.sh \| NATIVE=1 bash` | installs the tools on the host itself, then builds Loop ([Option C](#option-c-on-a-linux-computer-without-docker)) |
| A Linux-built `Loop.app.tar.gz` | `./run-in-apple-simulator.sh Loop.app.tar.gz` | installs it on a freshly erased iPhone in the Mac's Simulator |
| No Linux computer | GitHub Actions | [Option E](#option-e-with-github-actions) |

The Linux computer with Docker, from [Build Loop](../README.md#build-loop-with-docker), is Option D: [details](DOCKER.md#the-docker-build-in-detail).

## Option A: on a Mac, in a Linux VM

A *VM* (virtual machine) is a computer simulated inside your computer. This keeps Apple's SDK on Apple hardware (our
reading of [Apple's terms](HOW-IT-WORKS.md#licenses-and-apples-terms); decide for yourself) and needs no Linux computer.

1. **Install Xcode** from the App Store or developer.apple.com, if it is not already there. Open it once.
2. **Install Homebrew** if you do not have it: <https://brew.sh>.
3. **Get this repository:**
   ```sh
   git clone https://github.com/dabear/loop-linux-build.git
   cd loop-linux-build
   ```
4. **Run it** (one command, no questions):
   ```sh
   ./run-in-lima.sh
   ```
   The first run installs [Lima](https://lima-vm.io), creates a Fedora VM called `iossim` (8 CPUs, 20 GB memory or
   less on a Mac with under 28 GB, 250 GB disk, grows as needed), and runs the setup and the build inside it. It
   takes a while the first time: roughly 10 minutes of downloads, 10 minutes of toolchain setup, then the Loop build.
5. **Look at the result:** when the build is done, the script runs Loop in Apple's Simulator on this Mac, on an
   erased iPhone called "Loop Linux build". `out/` has `Loop.app.tar.gz`, `build.log` and `apple-sim-screenshot.png`.
   `NO_SIM=1` stops after the build; `BUILD_ONLY=0` also tries the simulator inside the VM (it does not finish booting
   on Apple silicon yet).

To build again later (for example a newer Loop), run `./run-in-lima.sh` again; finished setup steps are skipped.
To build a different branch: `LOOP_BRANCH=main ./run-in-lima.sh`.

To remove everything: `limactl delete --force iossim`.

## Option B: on a Linux server with Docker, run on the Mac

The server builds; the Mac runs the result. The server only needs Docker, SSH access and about 60 GB of disk; the
simulator is not used there.

1. **On the Mac:** install Xcode and get this repository (steps 1 and 3 of Option A).
2. **Run it:**
   ```sh
   ./build-on-server.sh user@server
   ```
   It copies the scripts and your Xcode (about 10 GB, once; later runs copy only changes), builds the Docker image,
   runs the setup and the Loop build in a container with `BUILD_ONLY=1`, downloads `Loop.app.tar.gz` and the logs
   into `out/` (the logs also when the build fails), and runs the app in Apple's Simulator on an erased iPhone called
   "Loop Linux build".
3. **Look at the result:** the Simulator (DeviceHub in Xcode 27) shows Loop; `out/` has the app, `build.log` and
   `apple-sim-screenshot.png`.

With no Xcode on the Mac, it uses an `Xcode*.xip` in the server's `~/xcode` instead (downloaded there once with
`./get-xcode.sh --docker`, see [Get Xcode from Apple](XCODE.md#get-xcode-from-apple-one-off)), and then only downloads the
app, since Apple's Simulator needs Xcode on the Mac. If neither exists, it stops and prints that command.

To reuse an SSH connection you already have open (for example one that needed a password), start it with
`ssh -M -S ~/.ssh/server.sock -o ControlPersist=8h user@server` and run
`SSH="ssh -S ~/.ssh/server.sock" ./build-on-server.sh user@server`.

The image has the system packages baked in, and both `docker build` and the container use the host's network (Docker's
bridge network can be very slow behind a VPN; see [Troubleshooting](TROUBLESHOOTING.md#docker)).

The container keeps its downloads (simulator tool, Swift, SDK, Loop's source, build cache) in the Docker volume
`loop-linux-home`, so the second run takes minutes. It runs with `--privileged` because the simulator tool uses user
namespaces; use a server you trust. Note [Apple's terms](HOW-IT-WORKS.md#licenses-and-apples-terms): a server that is not a Mac runs
Apple's SDK outside them.

## Option C: on a Linux computer without Docker

One command, run on the Linux computer. It installs the tools on the computer itself:

```sh
curl -fsSL https://raw.githubusercontent.com/dabear/loop-linux-build/main/get.sh | NATIVE=1 bash
```

`get.sh` clones this repository into `~/loop-linux-build` (or updates it) and runs `run-on-linux.sh`, which:

1. **Finds Xcode** for the iOS SDK, in this order:
   - `XCODE_SRC`, if you set it;
   - `~/Downloads/Xcode*.xip`, `~/xcode/Xcode*.xip`, `~/xcode/Xcode*.app`, `~/Xcode*.app`, `/opt/Xcode*.app`;
   - with `XCODE_FROM=user@mac`: copies `/Applications/Xcode*.app` from that Mac over SSH (about 10 GB, once);
   - otherwise it stops before any download and says what to do, including the one-off
     `APPLE_ID=you@example.com ACCEPT_APPLE_TERMS=1 ./get-xcode.sh`
     ([Get Xcode from Apple](XCODE.md#get-xcode-from-apple-one-off)). It never signs in to Apple by itself.
2. Runs `setup-linux.sh`, then `build-loop.sh`.
3. Leaves the results in `~/loop-build-out/`.

Settings pass through as environment variables, for example:

```sh
curl -fsSL https://raw.githubusercontent.com/dabear/loop-linux-build/main/get.sh | NATIVE=1 XCODE_FROM=me@my-mac BUILD_ONLY=1 bash
```

**What this changes on the computer.** It checks the CPU type, memory and free disk first (about 80 GB). `sudo` may
ask for your password (for packages) unless it is passwordless; without a terminal to type it in, the script stops and
says so. On Debian and Ubuntu the setup switches `/bin/sh` to bash (Loop's build scripts need it), and on Ubuntu 24.04+
it allows unprivileged user namespaces (the simulator needs them); both without prompts. With `BUILD_ONLY=1` the
result is `~/loop-build-out/Loop.app.tar.gz`, ready for
[Apple's Simulator on a Mac](DOCKER.md#run-a-linux-build-in-apples-simulator). The Docker route changes none of these settings
on the computer, but its container runs with full access to the computer ([`--privileged`](DOCKER.md#privileged)).

## Option E: with GitHub Actions

A GitHub-hosted Linux machine builds Loop and gives you `Loop.app.tar.gz` as a download. It runs the same
`build-in-docker.sh`. Two workflows: **1 · Get Xcode (one time)** puts Xcode in the repository's cache (by default from GitHub's macOS runner, no
Apple ID needed), and
**2 · Build Loop** builds from it, by hand or every 3 days on its own (which also keeps the cached Xcode from expiring).
The Docker image is built once and kept in GitHub Container Registry. Read the license caveat first:
[docs/GITHUB-ACTIONS.md](GITHUB-ACTIONS.md). Using Apple's SDK on GitHub's Linux machines is outside Apple's terms
(see [Apple's terms](HOW-IT-WORKS.md#licenses-and-apples-terms)).
