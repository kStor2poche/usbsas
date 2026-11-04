# usbsas build

* [Requirements](#requirements)
* [Building on Debian](#debian)
* [Building on Alpine](#alpine)
* [Build options](#options)
* [Building with Docker](#docker)
* [Debian packages](#packages)
* [Alpine packages](#packages-alpine)
* [Live ISO](#liveiso)
* [Raspberry Pi image](#raspiiso)
* [Tests](#tests)

## <a name="requirements">Requirements</a>

usbsas is built with `cargo`, which fetches the Rust dependencies. It also
needs a few system libraries and tools:

| Dependency | Used by |
|------------|---------|
| Rust toolchain (`rustc`, `cargo`), recent stable, edition 2024 | everything |
| `pkgconf`, `clang`, `cmake`, `make` | building the vendored C libraries (FatFs, ntfs-3g) and the bindings |
| `protobuf-compiler` (`protoc`) | generating the protocol code (`usbsas-proto`) |
| `libseccomp` | sandboxing |
| `libusb-1.0`, `libudev` | accessing USB devices |
| `libssl`, `libkrb5` | network processes (TLS, Kerberos authentication) |
| `libdbus-1` | graphical client |
| `libfuse3` | `usbsas-fuse-mount` tool |
| `clamav-daemon`, `clamav-freshclam` | analyzer server (and integration tests) |

The vendored C libraries are already in the repository:

* [FatFs](http://elm-chan.org/fsw/ff/00index_e.html), to read and write exFAT
  (patched sources in `usbsas-fsrw/ff/src/ff`),
* [ntfs-3g](https://github.com/tuxera/ntfs-3g), to write NTFS (patched sources in
  `usbsas-fsrw/ntfs3g/src/ntfs-3g`).

## <a name="debian">Building on Debian</a>

These instructions target Debian 13 (trixie), the distribution used to build
the official packages. Other distributions work too, with their own package
names.

Install the dependencies:

```shell
$ sudo apt install -y --no-install-recommends \
      curl git make pkgconf clang cmake protobuf-compiler dpkg-dev \
      libseccomp-dev libusb-1.0-0-dev libudev-dev libssl-dev libkrb5-dev \
      libdbus-1-dev libfuse3-dev
```

usbsas uses recent Rust features: if the `rustc` packaged by the distribution
is too old, install the toolchain with [rustup](https://rustup.rs/) instead:

```shell
$ curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh
```

Then build everything:

```shell
$ git clone https://github.com/cea-sec/usbsas.git
$ cd usbsas
$ cargo build --release --workspace
```

The programs are in `target/release`. When running them from there, usbsas
looks for its processes in the same directory (see `USBSAS_BIN_PATH` below).

Without `--workspace`, only the default workspace members are built: the server, its
processes and the client (not the HID driver, the analyzer server nor the
tools). A single component can be built with `-p`:

```shell
$ cargo build --release
$ cargo build --release -p usbsas-hid
```

To try usbsas from the build directory, see [Running from the build
directory](./configuration.md#devrun) in the configuration documentation.

## <a name="alpine">Building on Alpine</a>
> [!NOTE]
> This was tested on Alpine 3.24 but may very well work on older and/or newer versions.

Install the build dependencies:
```shell
$ doas apk add 
```
as well as the runtime dependencies:
```shell
$ doas apk add eudev udev-init-scripts libusb libseccomp cage wayland-libs-egl font-noto font-noto-emoji clamav-daemon freshclam fuse3 seatd seatd-launch
```

Then build with the following command:
```shell
$ cargo build --release --workspace
```
> [!IMPORTANT]
> In this example, we use the `cargo` and `rust` packages provided by alpine because they link the musl dynamically for build scripts by default, which avoids a lot of hassles when building. **This is not the case by default when using binaries from rustup**. Still, you can then use `RUSTFLAGS='-C target-feature=-crt-static'` to force dynamic linking of the musl libc.

## <a name="options">Build options</a>
### Environment variables

Two paths are set at build time:

| Variable | Default | Description |
|----------|---------|-------------|
| `USBSAS_BIN_PATH` | the cargo target directory (e.g. `target/release`) | Where processes look for the executables of their children. Packages use `/usr/libexec`. |
| `USBSAS_CONFIG` | `/etc/usbsas/config.toml` | Default path of the configuration file. |

```shell
$ USBSAS_BIN_PATH=/usr/libexec USBSAS_CONFIG=/etc/usbsas/config.toml cargo build --release --all
```

### Features

| Feature | Crate | Default | Description |
|---------|-------|---------|-------------|
| `authkrb` | `usbsas-net` | no | Kerberos authentication with remote servers |
| `native-tls` | `usbsas-net` | yes | Use the system TLS library |
| `rustls` | `usbsas-net` | no | Use rustls instead of the system TLS library (the default `native-tls` feature must be disabled) |
| `landlock-enforce` | `usbsas-sandbox` | no | Fail if landlock rules can't be enforced by the kernel, instead of a best effort. Recommended for a kiosk station whose kernel is known. |
| `log-json` | `usbsas-utils` | no | Write logs as JSON objects (one per line), with the session id |
| `mock` | several | no | Replace real USB devices with files, see [Tests](#tests) |
| `integration-tests` | `usbsas-usbsas` | no | Deterministic reports (fixed date and hostname) for the integration tests |
| `allow-http` | `usbsas-net` | no | Allow plain HTTP and TLS < 1.3 (by default, only HTTPS with TLS >= 1.3 is allowed), for the integration tests |

Features of a dependency crate are enabled with its name, for example:

```shell
$ cargo build --release --all --features usbsas-sandbox/landlock-enforce,usbsas-utils/log-json
```

`mock`, `integration-tests` and `allow-http` are for tests only and must never be enabled in
a production build.

## <a name="docker">Building with Docker</a>

`debian/Dockerfile` describes the build environment used by the continuous
integration and for releases (Debian trixie with all the dependencies,
`cargo-deb`, `live-build` and ClamAV). Building in this container gives the
same result as the official packages, without installing anything on the host:

```shell
$ docker build -t usbsas-builder:debian -f debian/Dockerfile .
$ docker run -t -u $(id -u):$(id -g) -v $(pwd):/SRC \
      --env CARGO_HOME=/SRC/target/.cargo \
      usbsas-builder:debian \
      cargo build --release --all
```

## <a name="packages">Debian packages</a>

Packages are built with [cargo-deb](https://github.com/kornelski/cargo-deb):

```shell
$ cargo install cargo-deb
```

Build all the packages with the Makefile (it builds with
`USBSAS_BIN_PATH=/usr/libexec`):

```shell
$ make -C debian pkgs
```

or in the Docker container:

```shell
$ docker run -t -u $(id -u):$(id -g) -v $(pwd):/SRC \
      --env CARGO_HOME=/SRC/target/.cargo \
      usbsas-builder:debian \
      make -C debian pkgs
```

Packages are written in `target/debian`:

| Package | Crate | Content |
|---------|-------|---------|
| `usbsas-server` | `usbsas-usbsas` | server and its processes, configuration file, systemd service, udev rule, modprobe configuration disabling `usb_storage` and `uas` |
| `usbsas-kiosk` | `usbsas-client` | graphical client and its systemd service (in the `cage` kiosk compositor) |
| `usbsas-hid` | `usbsas-hid` | user space HID driver, its service, udev rule, modprobe configuration disabling the kernel HID drivers |
| `usbsas-analyzer-server` | `usbsas-analyzer-server` | demo analyzer server and its service |
| `usbsas-tools` | `usbsas-tools` | standalone tools |

A single package can also be built with `cargo-deb`, but make sure to set
`USBSAS_BIN_PATH` when building the binaries:

```shell
$ USBSAS_BIN_PATH=/usr/libexec cargo build --release --all
$ cargo-deb --no-build -p usbsas-usbsas
```

What each package installs is described in the [kiosk
documentation](./kiosk.md#packages).

## <a name="packages-alpine">Alpine packages</a>
> [!WARNING]
> This package is only meant to be used as a quick and easy way to setup a demo on a Raspberry Pi using the procedure described in [Raspberry Pi image](#raspiiso). The provided OpenRC services are **NOT** hardened!!

Once a build environment is set up on your machine (see [this Alpine wiki page](https://wiki.alpinelinux.org/wiki/Abuild_and_Helpers#Setting_up_the_build_environment) for a guide), you may build the `usbsas` meta-package found in `alpine/apk` by going there and executing
```shell
$ abuild
```

The resulting packages will be present in `~/packages/alpine/$(uname -m)/` which is a [local repository](https://wiki.alpinelinux.org/wiki/Repositories#) in and of itself.

As such you can install the resulting package with
```shell
$ apk add -X "~/packages/alpine/$(uname -m)/" usbsas
```

## <a name="liveiso">Live ISO</a>

The usbsas live ISO is a live Debian system with the usbsas packages
installed. It boots from a USB drive or a CD-ROM and runs from memory, so the
boot medium can be removed once booted.

**It is only meant to try usbsas, not for production**: `usbsas-hid` isn't
installed, it uses the demo analyzer server, and the system isn't hardened.

It can be downloaded from the [release
page](https://github.com/cea-sec/usbsas/releases/latest) or
built with the following instructions:

```shell
$ sudo apt install live-build
$ make -C debian all
```

The image is `debian/live-iso/usbsas-X.Y.Z-amd64.hybrid.iso`. `live-build`
needs root privileges (the Makefile uses `sudo`).


Write it to a USB drive (with `dd`) or burn it on a
CD-ROM, then boot from it.

Since it runs from memory, a machine with at least 4 GB of RAM is recommended:
half of it is used for `/tmp`, and each transfer needs about 3 times its size
in `/tmp`.


## <a name="raspiiso">Raspberry Pi Alpine image</a>
A [diskless mode](https://wiki.alpinelinux.org/wiki/Diskless_Mode) Raspberry Pi image based on Alpine can be built using the compose file found in `alpine/compose.yaml`.

> [!WARNING]
> This image is only meant to be used as a quick and easy way to setup a demo on a Raspberry Pi. A production setup would need a properly hardened boot chain and Alpine image as well as properly hardened services (see #669).  
> Also note that the hid drivers are built into the `linux-rpi` kernel, preventing `usbsas-hid`'s configs from disabling them. You would need to rebuild the kernel with these drivers as modules (or simply disabled) in order for `usbsas-hid` to be working properly.

> [!NOTE]
> While this is limiting in terms of security, it allows one to quickly test configs with an easy reset option if something goes wrong, only saving what sticks with [`lbu`](https://wiki.alpinelinux.org/wiki/Alpine_local_backup_(LBU)).

One can build the images with the following commands after having installed `qemu-user-static` and setup `qemu-user-static-binfmt` in the case of an aarch64 Raspberry Pi (3 to 5) and a non-aarch64 host.  
The target cpu architecture can be set in the `alpine/compose.yaml` file for both images, e.g. if you were to compile usbsas for an armv7 Raspberry Pi.
```shell
# with podman (using the podman-compose plugin)
$ podman compose build apk_build_base img_build_base
# with docker
$ sudo -g docker docker compose build apk_build_base img_build_base
```
This provides you with a base to build the usbsas alpine package for the right architecture as well as default scripts for building a Raspberry Pi image with the usbsas packages generated using the previous image.  
By default, it will use the `rpiimg_usbsas` profile, generating a `.img.gz` file that can be directly unzipped and flashed to an sd card. [Should you want to partition the SD card yourself](https://wiki.alpinelinux.org/wiki/Raspberry_Pi#Manual_method), you can also override the default `command` of the `img_build_base` image in `alpine/compose.yaml` to use the `rpi_usbsas` profile which instead generates a `.tar.gz`, the contents of which you can copy in the created partition.

You can build the package and image with defaults in one go simply with:
```shell
# with podman (using the podman-compose plugin)
$ podman compose up
# with docker
$ sudo -g docker docker compose up
```

You can of course provide another entrypoint, should you wish to tweak some settings before building the apk or [building the image with mkimage.sh](https://wiki.alpinelinux.org/wiki/How_to_make_a_custom_ISO_image_with_mkimage#Create_the_ISO) using the commented-out lines in `alpine/compose.yaml`.

Also note that you can run both images separately using
```shell
# with podman (using the podman-compose plugin)
$ podman compose up apk_build_base
$ podman compose up --no-deps img_build_base
# with docker
$ sudo -g docker docker compose up apk_build_base
$ sudo -g docker docker compose up --no-deps img_build_base
```

## <a name="tests">Tests</a>

Format and lint checks run by the continuous integration:

```shell
$ cargo fmt --all --check
$ cargo clippy --all
```

Unit tests:

```shell
$ cargo test --all --exclude usbsas-usbsas
```

### Integration tests

The integration tests (`usbsas-usbsas/tests`) run complete sessions: USB to
USB, USB to network, network to USB and USB to command transfers, wipe,
maximum depth... They use the `mock` feature, which replaces real USB devices
with files, and start a local analyzer server, so `clamd` and an up to date
ClamAV database (`freshclam`) are needed.

```shell
$ cargo build --release --all --features mock,integration-tests,usbsas-net/allow-http
$ cargo test --release -p usbsas-usbsas --features integration-tests
```

### Using files as devices

With the `mock` feature, usbsas lists two fake devices backed by files instead
of the plugged USB devices. This is useful for development, or to read a disk
image dumped from a device:

```shell
$ cargo build --release --all --features mock
$ export USBSAS_MOCK_IN_DEV=/path/to/source_image.img
$ export USBSAS_MOCK_OUT_DEV=/path/to/destination_image.img
$ ./target/release/usbsas-usbsas -s
```
