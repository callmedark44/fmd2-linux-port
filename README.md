# FMD2 for Linux

A native **Linux port of [FMD2 — Free Manga Downloader 2](https://github.com/dazedcat19/FMD2)**,
the free, open-source manga manager and downloader written in Object Pascal
(Lazarus / Free Pascal).

It runs on Linux with the Qt6 widgetset, keeps its data in the usual XDG
locations, and ships as an AppImage, a Debian package and an Arch package,
with in-app auto-update from this repo's releases.

## Download

Grab the latest build from
[**Releases**](https://github.com/callmedark44/fmd2-linux-port/releases/latest):

- **AppImage** (any distro): `FMD2-*-x86_64.AppImage` — `chmod +x` and run;
  it updates itself in place when a new release appears.
- **Debian/Ubuntu**: `fmd2_*_amd64.deb` — `sudo apt install ./fmd2_*_amd64.deb`
- **Arch**: `fmd2-*-x86_64.pkg.tar.zst` — `sudo pacman -U fmd2-*.pkg.tar.zst`
- **Tarball**: binary + data dirs + licenses, for manual installs.

> [!IMPORTANT]
> **This is a port, not an actively maintained fork.** It works — it builds,
> packages and runs — but I might not keep maintaining it. Use it as-is;
> issues and pull requests may go unanswered.

## Credits

All credit for the original application goes to **dazedcat19** and the
Free Manga Downloader contributors:

- Original project: [github.com/dazedcat19/FMD2](https://github.com/dazedcat19/FMD2)
- This repository only contains the Linux port changes on top of upstream FMD2,
  synced to upstream master `48555a0` (2.0.35.0+7, 2026-12-30).
- Linux port modifications by callmedark44, 2026-10-08 (details in
  [docs/LINUX_PORT.md](docs/LINUX_PORT.md) and the git history; the
  pristine upstream snapshot is the `d0f4794` baseline commit; upstream syncs
  land as snapshot merges parented on it).
- Unofficial port: not affiliated with or endorsed by the original project.

FMD2 is released under the **GPLv2** — see [license.txt](license.txt),
[licenses/THIRD-PARTY-LICENSE.txt](licenses/THIRD-PARTY-LICENSE.txt) and the
full license texts in [licenses/](licenses/).

## Requirements

- Arch Linux (the port is developed and packaged for Arch; see the soname
  note below). Toolchain: Lazarus ≥ 4.8 with the Qt6 bindings `qt6pas`, and
  FPC 3.2.2 or 3.2.4 — both are built and smoke-tested in CI (Debian
  trixie and Arch jobs); see [docs/LINUX_PORT.md](docs/LINUX_PORT.md).
- Libraries: sqlite, openssl, pcre2, libwebp, brotli, zstd, lua54, duktape, 7zip
- Soname note: the binary links versioned sonames (`libduktape.so.207`,
  `libpcre2-8.so.0`, `liblua5.4.so.5.4`). The AppImage bundles its
  libraries; the .deb is built on Debian trixie for Debian/Ubuntu.

On Arch:

```sh
sudo pacman -S --needed fpc lazarus qt6pas sqlite openssl pcre2 libwebp \
  brotli zstd lua54 duktape 7zip
```

## Build

```sh
./scripts/build-deps.sh    # fetch + patch pinned third-party Lazarus packages (once)
lazbuild --lazarusdir=/usr/lib/lazarus --build-mode=Linux --widgetset=qt6 mangadownloader/md.lpi
./bin/x86_64-linux/fmd
```

### Arch package

```sh
cd packaging/arch
makepkg -si
fmd
```

Note: the PKGBUILD builds **from the working tree** (`source=()` — it is not
an AUR-ready package and there is no pinned source tarball yet). Building
pollutes the checkout with `3rd/`, `bin/` and other build output.

## Continuous integration

Every push and pull request runs [.github/workflows/build.yml](.github/workflows/build.yml):
Arch and Debian trixie jobs build the pinned third-party packages, compile
`fmd`, run headless Linux startup smoke tests (the binary, the AppImage and
the installed .deb must each stay up under offscreen Qt and create their
settings), and produce the AppImage, .deb, Arch package and release tarball.
Tagging a release publishes all of them. CodeQL analyzes the workflows,
JavaScript and Python on every push.

## What changed for Linux

- XDG config/data/cache paths (`~/.config/fmd2`, `~/.local/share/fmd2`)
- Qt6 widgetset, correct process spawning and path handling on Linux
- OpenSSL 3 dynamic TLS (certificate verification stays enabled)
- Lua website modules loaded from the XDG data directory
- AppImage, .deb and Arch packaging, `.desktop` entry and icons
- In-app auto-update from this repo's GitHub releases

Port details live in [docs/LINUX_PORT.md](docs/LINUX_PORT.md).

## Known limitations

- **Browser link-drag is unverified on Qt6**: dragging a link (not a file)
  from a browser onto the main window/drop target has never been tested
  interactively, and LCL's Qt drop handling may hand the app empty strings
  for non-local URLs. File drops and paste-URL are the reliable paths until
  this is tested on a real desktop.
- The in-app updater checks this repo's releases and downloads the new
  AppImage; running as an AppImage it replaces itself and restarts,
  otherwise the AppImage is saved to `~/Downloads` and launched.
