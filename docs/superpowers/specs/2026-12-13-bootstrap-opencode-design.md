# Minimal OpenCode Bootstrap Design

Date: 2026-12-13
Status: Revised per user corrections, 2026-12-13 (apt kept, sources
disabled; prefix changed to dev.samura)

## Intent

Build a minimal Termux bootstrap zip for a statically linked OpenCode
binary on Android. The bootstrap is OpenCode's runtime rootfs: it supplies
the external binaries and libraries OpenCode execs (shell, search, git,
Python proxy/helpers), plus apt/dpkg for a future install feature —
without promising any package repository today.

## Goals

- Packages are built for the `dev.samura` prefix
  (`/data/data/dev.samura/files/usr`).
- Bootstrap's top-level package list is exactly the 21 seed packages
  below; everything else arrives automatically as dependencies (the full
  closure is larger than the seed list — that is expected, see below).
- All binaries/libraries OpenCode's helpers need are present (including
  `python3` for the proxy and `flock` for the proxy watchdog).
- apt and dpkg binaries are present (~13 MB installed for apt + dpkg +
  closure), dpkg registration and the second-stage script are intact and
  untouched, and apt ships with **no repositories enabled**.

## Non-goals

- No enabled apt sources, and no installing official Termux repo debs
  into this fork's prefix (see Repository decision).
- No termux-tools or termux-api (their commands are only used, guarded
  with `|| true`, by optional theme scripts).
- No editor/network/default-tool extras (nano, lsof, net-tools, etc.)
  as top-level packages.
- No changes to any package's `TERMUX_PKG_DEPENDS` except removing
  `termux-tools` from bash (below). In particular, `packages/apt` is not
  patched: sources are disabled only in the generated bootstrap.

## Repository decision (fork-prefix problem)

The appId is `dev.samura` (set in `scripts/properties.sh:467` by this
change), so bootstrap packages are rebuilt for
`/data/data/dev.samura/files/usr`, while official Termux repo debs are
built for `com.termux`. Installing official-repo packages under the fork
prefix is per-package roulette: `LD_LIBRARY_PATH` (set by the app env)
saves library loading and rustc/clang find sysroots relative to the exe
(probable rust works), but packages with compiled-in absolute paths —
git's exec-path, openssl's cert dir, python sysconfig scripts — break
subtly.

Decision (option 1, recommended by user): **ship apt with no sources
enabled** — `etc/apt/sources.list` (and any `sources.list.d/*.list`)
present but every `deb`/`deb-src` line commented out, dpkg metadata
intact, apt available for the future. Zero broken promises; the
second-stage script stays untouched because a real dpkg binary now
satisfies its `dpkg --version` call. Deciding which repositories to
enable is deferred until an "install packages" feature is actually
designed (a repo built for this fork's prefix is the expected answer).

## Approaches considered

- **A. Literal list swap only.** Rejected alone in its original form:
  the retained second-stage script failed at `dpkg --version` because
  the bootstrap had no dpkg binary. (Keeping apt, below, removes that
  failure without any second-stage patch.)
- **B. List swap + `--android10`.** Rejected: postinst scripts are then
  never registered or run, and it changes the documented build command.
- **C. List swap + strip all plumbing (initially approved, superseded).**
  Superseded: the second-stage script is the entry point that runs
  postinst scripts, so it stays.
- **D. List swap + stubbed dpkg version (superseded).** Keeping the
  second stage but stubbing its dpkg version. Superseded by keeping apt:
  a real dpkg makes the stub unnecessary, so the second-stage template
  is not modified at all.
- **E. 21 seeds including apt, sources disabled (chosen).** Seed list
  gains `apt` (dpkg and the rest of apt's closure auto-pull); the
  bootstrap generation step comments out all apt sources after
  extraction; bash still drops `termux-tools`.

## Top-level packages (21) and why each is needed

This is a seed list, not the full closure. Building these 21 auto-pulls
dependencies, e.g. openssl, zlib, pcre2, readline, ncurses, libiconv,
libgmp, libc++, libandroid-selinux, libandroid-glob, libexpat, libcurl
with libnghttp2/libnghttp3, libngtcp2, libssh2, less (git and dpkg depend
on it), python's closure (gdbm, libffi, libsqlite, liblzma, zstd, ...),
util-linux's (libcap-ng, libsmartcols, ...), and apt's closure (gpgv,
libgcrypt, libgnutls, liblz4, liblzma, xxhash, zstd, bzip2, xz-utils,
libmd, termux-keyring, termux-licenses, dpkg itself, ...). That is
expected — do not add any of them by hand.

The first 18 were specified by the user; `python` was added at the user's
direction ("need python too"); `util-linux` was proposed for `flock` and
approved by the user; `apt` was added last per the user's instruction to
keep it with sources disabled.

| Package | Why it is needed |
|---|---|
| bash | Shell OpenCode execs for commands/scripts (`/bin/bash`); interactive/login shell, `etc/profile`. |
| dash | Lightweight `/bin/sh` for helper scripts (wrapper and watchdog scripts use `sh`). |
| coreutils | `ls cat cp mv rm mkdir mktemp date nohup sleep wc dirname readlink env sha256sum timeout` etc., used by OpenCode, its helpers, and shell tasks. |
| diffutils | `diff` for OpenCode edit/snapshot comparisons. |
| findutils | `find`/`xargs` for file search and command plumbing. |
| grep | Text search fallback to ripgrep; used directly by helper scripts. |
| sed | Stream editing used by wrapper/theme scripts and shell tasks. |
| tar | Archive creation/extraction (snapshots, exports). Its dependencies (`packages/tar/build.sh:9`) contain no libbz2. |
| gzip | `tar -z` compression/decompression support for tar. |
| procps | `ps pgrep pkill kill`; watchdog uses `pkill -fx` for the proxy. |
| libbz2 | Direct dependency of python (bz2 module, `packages/python/build.sh:22`), unzip (`packages/unzip/build.sh:9`), and apt (`packages/apt/build.sh:10`), so the closure pulls it regardless; listing it is harmless. Not for tar: tar does not link libbz2. |
| termux-core | Core Termux runtime libraries/constants that termux-exec builds on; essential package. |
| termux-exec | LD_PRELOAD exec interception so `$PREFIX/bin/...` shebangs and ELF interpreters resolve correctly on Android; essential package. |
| ca-certificates | TLS bundle at `etc/tls/cert.pem` (`SSL_CERT_FILE` in the OpenCode wrapper); needed by OpenCode HTTPS, git/libcurl, and python ssl. Also pulled by openssl, listed explicitly to guarantee the bundle. |
| git | OpenCode git integration: status/diff/snapshots/commits and user coding tasks. |
| ripgrep | OpenCode's search backend (`rg`); binary references ripgrep for searching. |
| patch | Applying patches/diffs from OpenCode edits and shell tasks. |
| unzip | Extracting zip archives (artifacts, attachments, packages). |
| python | Provides `python3` (`TERMUX_PKG_PROVIDES="python3"`, `packages/python/build.sh:27`) for OpenCode's proxy (`proxy.py`, stdlib-only imports) and watchdog/theme helpers. User-directed addition. |
| util-linux | Provides `flock`, required for single-instance locking by `proxy-watchdog.sh:23`, plus `setsid`/`uuidgen` utilities. Added on audit evidence, approved by user. It is also in termux-tools' closure, but after the bash patch below that path is gone, so the explicit listing is what guarantees `flock`. |
| apt | Package-manager binaries (apt + auto-pulled dpkg and closure, ~13 MB installed) so a future install-packages feature has a working package manager and dpkg metadata/second-stage stay intact with zero patches. Ships with no sources enabled (see Repository decision). User-directed addition. |

Dependencies of the above are **not** listed; `build-package.sh` pulls
them automatically.

## Changes

1. `scripts/properties.sh`
   - Line 467: `TERMUX_APP__PACKAGE_NAME="com.termux"` →
     `TERMUX_APP__PACKAGE_NAME="dev.samura"`. Everything else derives
     from this one variable (`TERMUX_APP_PACKAGE`,
     `TERMUX_APP__DATA_DIR` at line 488, rootfs, `TERMUX__PREFIX`,
     home), so the built prefix becomes
     `/data/data/dev.samura/files/usr` and `properties.sh`'s own
     validation (run on source) applies to the new name. Comment
     examples elsewhere in the file still mention `com.termux` as the
     upstream default; they are inert and left alone.
2. `scripts/build-bootstraps.sh`
   - Help text (line 311): update the stated default app package from
     `'com.termux'` to `'dev.samura'` to match `properties.sh`.
   - Replace the conditional `PACKAGES` block in `main()` (currently
     lines 425-465: command-not-found/proot, gawk, less, psmisc,
     termux-keyring as top-level, termux-tools, ed, debianutils,
     dos2unix, inetutils, lsof, nano, net-tools, etc.) with unconditional
     assignments for exactly the 21 seed packages above. (`apt` was
     previously conditional on non-Android-10 mode; it is now an
     unconditional seed, and `BOOTSTRAP_ANDROID10_COMPATIBLE` stays
     `false` by default so dpkg registration in `extract_debs`
     (lines 174-196) and second-stage generation
     (`add_termux_bootstrap_second_stage_files`, lines 202-230, call at
     line 486) remain active.) The `--add` handling after the block
     stays unchanged.
   - After `extract_debs` in the per-arch loop, disable apt sources in
     the bootstrap rootfs: comment out every enabled `deb`/`deb-src`
     line (including leading-whitespace forms apt accepts) in
     `etc/apt/sources.list` and any `etc/apt/sources.list.d/*.list`, and
     comment out whole deb822 `etc/apt/sources.list.d/*.sources` files
     (files that exist; the apt package writes the official
     `com.termux` repo into `sources.list` at
     `packages/apt/build.sh:74-80`, so it must be disabled here rather
     than by patching the apt package). Leave already-commented lines
     and the rest of the file intact.
   - Fix the `-f` cleanup (found via CI run 49044173993): it referenced
     `TERMUX_BUILT_PACKAGES_DIRECTORY_FOR_ARCH`, whose assignment was
     removed in 81e751dfa5, so `-f` expanded to `rm -f /*` and aborted
     under `set -e`. It now removes markers from the single
     `TERMUX_BUILT_PACKAGES_DIRECTORY` the build actually uses
     (`scripts/build/termux_step_setup_variables.sh:63`), guarded
     against an empty value.
   - Zip destination is `output/bootstrap-<arch>.zip`, not the repo
     root: the restricted Docker AppArmor profile
     (`scripts/profile-restricted.apparmor:59-61`) denies writes to the
     mounted repo root except under `output/**`, which silently lost
     the zip in CI run 49045487095 (`mv` permission denied, swallowed by
     the `|| return` call site's `set -e` suppression). The `mv` is now
     fatal (`|| return 1`) and the workflow reads/uploads from
     `output/`.
3. `packages/bash/build.sh`
   - Line 8: remove `termux-tools` from `TERMUX_PKG_DEPENDS`, leaving
     `libandroid-support, libiconv, readline (>= 8.3)`. This patch is
     load-bearing: without it, building bash drags in termux-tools'
     whole closure (curl, dialog, gawk, psmisc, termux-am, ...) even
     though termux-tools is not in the seed list. `TERMUX_PKG_RECOMMENDS`
     is unchanged (recommends are not built).
4. `.github/workflows/build-bootstrap-opencode.yml` (new)
   - Manual-dispatch-only workflow (`workflow_dispatch`, no push/PR
     triggers) on `ubuntu-26.04`: loads the Docker builder image, frees
     disk space, runs the exact build command above, audits the zip
     (required files present, `bin/termux-info` absent, apt sources
     commented), and uploads `bootstrap-aarch64.zip` as an artifact.
     This exists because the upstream `bootstrap_archives.yml` only
     runs on schedule/manual dispatch in `termux/termux-packages`
     itself and builds from published debs, while a local build on the
     `com.termux` Termux device is blocked (no Docker, hardcoded
     `/home/builder/...` paths in `build-bootstraps.sh`, apt/libbz2
     refuse on-device builds, and the `dev.samura` prefix is not
     writable from that app).
5. No other file changes. `scripts/bootstrap/termux-bootstrap-second-stage.sh`
   is untouched: with dpkg present, its `dpkg --version` call succeeds
   and postinst scripts run as upstream intends.

## Build

    ./scripts/run-docker.sh ./scripts/build-bootstraps.sh --architectures aarch64 -f

Unchanged from the user's specification.

## Verification

- `bash -n` on the changed shell files, and
  `bash -c 'source scripts/properties.sh; echo "$TERMUX__PREFIX"'`
  prints `/data/data/dev.samura/files/usr` with exit 0 (sourcing runs
  `properties.sh`'s variable validation, so a bad package name fails
  here instead of at build time).
- Extract the top-level `PACKAGES` assignments and diff against the
  expected 21-package seed set; confirm no duplicates and no excluded
  top-level names (termux-tools, gawk, nano, ...). Dependencies in the
  built zip exceeding this set are expected closure, not a failure.
- Confirm the sources-disable step exists in `build-bootstraps.sh` and
  that `extract_debs`/second-stage generation blocks are unchanged.
- `git diff` review: only the files above change.
- Workflow file parses as YAML and contains the audit step (the audit
  itself runs in CI on dispatch; locally only its shell logic can be
  syntax-checked with `bash -n` on the extracted script).
- Run the build command above where Docker is available. This Termux
  device environment may lack Docker; if the build cannot run here,
  report that honestly rather than claiming success.
- If `bootstrap-aarch64.zip` is produced, audit it:
  present — `bin/bash`, `bin/sh`, `bin/git`, `bin/rg`, `bin/python3`,
  `bin/flock`, `bin/apt`, `bin/dpkg`, `etc/tls/cert.pem`,
  `etc/apt/sources.list`, `var/lib/dpkg/status`, the second-stage
  script and the `profile.d` fallback;
  absent — `bin/termux-info` (termux-tools marker);
  sources — `etc/apt/sources.list` present with no enabled
  `deb`/`deb-src` line (every repo line commented, leading-whitespace
  forms included) and no enabled deb822 `*.sources` stanza. Presence is
  judged after restoring the zip's `SYMLINKS.txt` symlinks (e.g.
  `bin/sh`, `bin/python3` exist only as `SYMLINKS.txt` entries in the
  zip), as the workflow audit does.

## Constraints / left to the builder

- Package order in the seed list does not affect the result
  (`build-package.sh` resolves dependencies; `extract_debs` extracts all
  built debs); keep the user's original order with `python`,
  `util-linux`, and `apt` appended in that order.
- Subpackages of listed packages (e.g. `ca-certificates-java`,
  `python-ensurepip-wheels`, `apt-transport-tor`) build and extract
  automatically; do not list them.
- Prefix: `scripts/properties.sh:467` now sets `dev.samura`, so all
  derived paths (data dir, rootfs, `TERMUX__PREFIX`, home) move to
  `/data/data/dev.samura/...`. One hardcoded `com.termux` remains at
  `scripts/build/termux_step_setup_cgct_environment.sh:43` (a glibc/cgct
  tmp prefix); glibc/cgct packages are not part of this bionic
  bootstrap, so it is left untouched and noted here as a known fork
  leftover if glibc builds are ever added. The no-sources decision
  above assumes the fork prefix differs from `com.termux` — now
  literally true in this tree — which is why official-repo sources stay
  disabled until a repo decision is made.
