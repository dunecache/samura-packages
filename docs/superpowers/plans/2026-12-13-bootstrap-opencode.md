# Minimal OpenCode Bootstrap Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make `scripts/build-bootstraps.sh` produce a minimal aarch64 bootstrap zip whose 21-package seed list covers everything the statically linked OpenCode binary and its Python helpers need, with dependencies auto-pulled, apt/dpkg present but no apt sources enabled, and the upstream second stage intact.

**Architecture:** Three-file shell change. `scripts/properties.sh` forks the app package to `dev.samura` (prefix `/data/data/dev.samura/files/usr`); `scripts/build-bootstraps.sh` gets a fixed unconditional seed list (including `apt`, whose dpkg closure auto-pulls) and, after extracting debs into the bootstrap rootfs, comments out every apt source so no `com.termux`-built official repo is promised to the `dev.samura` prefix; everything else in the script (dpkg registration, second-stage generation) stays as-is. `packages/bash/build.sh` drops `termux-tools` so bash stops dragging the default bootstrap back in. `build-package.sh` resolves the full dependency closure automatically.

**Tech Stack:** Bash, Termux package build system (`build-package.sh`, `run-docker.sh`), Python 3 (audit scripts only).

**Spec:** `docs/superpowers/specs/2026-12-13-bootstrap-opencode-design.md`
(Revision history: approach C stripped all plumbing; approach D kept the
second stage with a stubbed dpkg version. Both are superseded by approach
E per the user's 2026-12-13 correction: keep apt, disabling its sources
in the bootstrap instead — so `termux-bootstrap-second-stage.sh` is not
modified at all, and libbz2's justification is python/unzip/apt, not tar.
The prefix change to `dev.samura`, requested 2026-12-13, is folded into
Task 1.)

## Global Constraints

- Seed `PACKAGES` set is exactly these 21, in this order: `bash dash coreutils diffutils findutils grep sed tar gzip procps libbz2 termux-core termux-exec ca-certificates git ripgrep patch unzip python util-linux apt`.
- The seed list is **not** the full closure. Building it will auto-pull e.g. openssl, zlib, pcre2, readline, ncurses, libiconv, libgmp, libc++, libandroid-selinux, libandroid-glob, libexpat, libcurl with libnghttp2/libnghttp3, libngtcp2, libssh2, less (git and dpkg depend on it), python's closure (gdbm, libffi, libsqlite, liblzma, zstd, ...), util-linux's (libcap-ng, libsmartcols, ...), and apt's (dpkg, gpgv, libgcrypt, libgnutls, liblz4, liblzma, xxhash, zstd, bzip2, xz-utils, libmd, termux-keyring, termux-licenses, ...; ~13 MB installed for apt+dpkg+closure). That is expected — do not add any of them by hand.
- Only three source files change: `scripts/properties.sh:467` (app package `com.termux` → `dev.samura`), `scripts/build-bootstraps.sh` (package block, help-text default, sources-disable step), and `packages/bash/build.sh:8`. The spec and this plan are committed once, in Task 1.
- `BOOTSTRAP_ANDROID10_COMPATIBLE` stays `false`; dpkg registration in `extract_debs`, `add_termux_bootstrap_second_stage_files` (definition and call), and `scripts/bootstrap/termux-bootstrap-second-stage.sh` all stay **untouched**. `--add`, `--android10`, `--architectures`, and `-f` handling stays working; the `--add` dedup block after the package list is untouched.
- Apt sources are disabled only in the generated bootstrap (after `extract_debs`), never by patching `packages/apt/build.sh`: comment every enabled `deb`/`deb-src` line (leading-whitespace forms included) in `etc/apt/sources.list` and any `etc/apt/sources.list.d/*.list` present in the rootfs, and comment out whole deb822 `*.sources` files.
- Repository decision is deferred: no repo is enabled, and nothing in this change promises that official `com.termux` debs work under the `dev.samura` prefix (compiled-in-path breakage: git exec-path, openssl cert dir, python sysconfig; rust likely works via `LD_LIBRARY_PATH`/relative sysroot but is not relied on).
- `packages/bash/build.sh`: only the `TERMUX_PKG_DEPENDS` line changes (remove `, termux-tools`); `TERMUX_PKG_RECOMMENDS` stays unchanged.
- Build command is unchanged: `./scripts/run-docker.sh ./scripts/build-bootstraps.sh --architectures aarch64 -f`.
- Zip must contain: `bin/bash`, `bin/sh`, `bin/git`, `bin/rg`, `bin/python3`, `bin/flock`, `bin/apt`, `bin/dpkg`, `etc/tls/cert.pem`, `etc/apt/sources.list` (all repo lines commented), `var/lib/dpkg/status`, the second-stage script, and the `profile.d` fallback. Zip must **not** contain `bin/termux-info` (termux-tools marker) or any enabled `deb`/`deb-src` source line.
- Baseline is commit `1e6ed3cb18` (master, clean tree when the spec was written); all line numbers below refer to that baseline (Task 1 changes `scripts/properties.sh:467` to `dev.samura`; the cgct tmp-prefix hardcode at `scripts/build/termux_step_setup_cgct_environment.sh:43` is a known leftover, out of scope). Re-read each file region before editing.

## Review Focus

- **Apt present but promise-free:** a user running `apt update` in the bootstrap must get no package lists and no official-repo packages silently targeted at the wrong prefix — every `deb`/`deb-src` line in the shipped `sources.list` is commented. Pinned by Task 1's audit (disable step present in the script) and Task 3's zip sources check.
- **Second stage works because dpkg is real:** first login shell runs the `profile.d` fallback → second stage → its `dpkg --version` call succeeds against the shipped dpkg, postinst scripts run, exit 0. Pinned by Task 3's present checks for `bin/dpkg`, `var/lib/dpkg/status`, second-stage script, and fallback — and by the diff review proving the template was not touched.
- **Fork-prefix roulette stays out:** if a future change enables the official repo, compiled-in-path packages (git exec-path, openssl cert dir, python sysconfig) break subtly under `dev.samura` even though rust happens to work; this plan must not "helpfully" uncomment sources while implementing. Pinned by Task 1's prefix audit + properties-source test, Task 1 Step 4's code (only comment, never uncomment), and Task 3's disabled-sources check.
- **Excluded tool re-enters as a dependency:** `less` via git/dpkg is expected closure; `termux-tools` must not re-enter once bash is patched (its closure includes curl/dialog/gawk/psmisc/termux-am and, ironically, util-linux — `flock` must come from the explicit seed entry, not from termux-tools). Pinned by Task 2's bash audit and Task 3's absent `bin/termux-info` check.
- **Builder without Docker:** on a host without Docker the build step fails loudly; static audits must still pass and the failure must be reported verbatim, never claimed as a successful build. Pinned by Task 3's expected-output wording.

---

### Task 1: Fork prefix to dev.samura, seed list, and apt-sources step

**Files:**
- Modify: `scripts/properties.sh:467` (app package name)
- Modify: `scripts/build-bootstraps.sh:311` (help-text default), `scripts/build-bootstraps.sh:425-465` (package block), `scripts/build-bootstraps.sh:482-486` (insert sources-disable step between `extract_debs` and second-stage generation)
- Test: inline Python audit (no test file added to the repo)

**Interfaces:**
- Consumes: spec seed list, seed-not-closure constraint, no-sources decision, and `dev.samura` prefix (above).
- Produces: all packages build for prefix `/data/data/dev.samura/files/usr` (`TERMUX__PREFIX`); `main()` builds exactly the 21 seed packages per architecture; after extraction, the rootfs's apt sources are all commented; dpkg registration and second-stage generation unchanged.

- [ ] **Step 1: Run the audit and verify it fails on the baseline**

Run:

```bash
python3 - <<'PY'
import re, sys
src = open("scripts/build-bootstraps.sh").read()
bash = open("packages/bash/build.sh").read()
stage = open("scripts/bootstrap/termux-bootstrap-second-stage.sh").read()
props = open("scripts/properties.sh").read()
expected = "bash dash coreutils diffutils findutils grep sed tar gzip procps libbz2 termux-core termux-exec ca-certificates git ripgrep patch unzip python util-linux apt".split()
found = re.findall(r'PACKAGES\+=\("([a-z0-9][a-z0-9-]*)"\)', src)
checks = {
  "package list == expected 21 in order": found == expected,
  "no duplicates": len(found) == len(set(found)),
  "app package is dev.samura": 'TERMUX_APP__PACKAGE_NAME="dev.samura"' in props,
  "android10 default stays false": 'BOOTSTRAP_ANDROID10_COMPATIBLE=false' in src,
  "second-stage generation retained": "add_termux_bootstrap_second_stage_files" in src,
  "second-stage template untouched (real dpkg call intact)": "dpkg_version=$(dpkg --version | head -n 1" in stage,
  "apt sources disabled in bootstrap step": "sources.list.d" in src and "Ship apt with no repositories enabled" in src,
  "bash depends exact": 'TERMUX_PKG_DEPENDS="libandroid-support, libiconv, readline (>= 8.3)"' in bash,
  "--add block preserved": 'ADDITIONAL_PACKAGES' in src and 'PACKAGES+=("$add_pkg")' in src,
}
for name, ok in checks.items(): print(("PASS " if ok else "FAIL ") + name)
sys.exit(0 if all(checks.values()) else 1)
PY
```

Expected: FAIL on package list, app package, apt-sources step, and bash depends; PASS on no-duplicates and the three preservation checks (android10 default, second-stage retention/template, `--add` block).

- [ ] **Step 2: Fork the app package to dev.samura**

In `scripts/properties.sh:467`, replace:

```bash
TERMUX_APP__PACKAGE_NAME="com.termux"
```

with:

```bash
TERMUX_APP__PACKAGE_NAME="dev.samura"
```

That single assignment cascades to `TERMUX_APP_PACKAGE`, `TERMUX_APP__DATA_DIR` (`/data/data/dev.samura`), rootfs, `TERMUX__PREFIX` (`/data/data/dev.samura/files/usr`), and home; leave the surrounding doc comments (which describe the upstream default) untouched. In `scripts/build-bootstraps.sh:311` help text, change `It defaults to 'com.termux'.` to `It defaults to 'dev.samura'.` (leave the pre-existing `scrips` typo as-is — out of scope).

- [ ] **Step 3: Replace the package block**

Replace `scripts/build-bootstraps.sh:425-465` (from `# Package manager.` through `PACKAGES+=("unzip")`, including all conditionals) with:

```bash
		# Seed packages needed by the statically linked OpenCode binary
		# and its helpers (python proxy/watchdog), plus apt/dpkg for a
		# future install feature (shipped with no sources enabled, see
		# below). This is not the full closure: dependencies of these
		# packages are pulled in automatically; do not list them here.
		PACKAGES+=("bash")
		PACKAGES+=("dash")
		PACKAGES+=("coreutils")
		PACKAGES+=("diffutils")
		PACKAGES+=("findutils")
		PACKAGES+=("grep")
		PACKAGES+=("sed")
		PACKAGES+=("tar")
		PACKAGES+=("gzip")
		PACKAGES+=("procps")
		PACKAGES+=("libbz2")
		PACKAGES+=("termux-core")
		PACKAGES+=("termux-exec")
		PACKAGES+=("ca-certificates")
		PACKAGES+=("git")
		PACKAGES+=("ripgrep")
		PACKAGES+=("patch")
		PACKAGES+=("unzip")
		PACKAGES+=("python")
		PACKAGES+=("util-linux")
		PACKAGES+=("apt")
```

Leave the `# Handle additional packages.` block immediately after it untouched. Do not edit the `BOOTSTRAP_ANDROID10_COMPATIBLE` default or `add_termux_bootstrap_second_stage_files`.

- [ ] **Step 4: Insert the apt-sources-disable step after extraction**

In the per-arch loop, between the `extract_debs` call (`scripts/build-bootstraps.sh:483`) and the `# Add termux bootstrap second stage files` comment (line 485), insert (preserving the file's tab indentation):

```bash
		# Ship apt with no repositories enabled. Official Termux debs are
		# built for com.termux, not this fork's prefix, so enabled sources
		# would promise packages whose compiled-in paths do not match.
		# Re-enable only with a repository built for this prefix.
		for sources_list in "${BOOTSTRAP_ROOTFS}/${TERMUX_PREFIX}/etc/apt/sources.list" "${BOOTSTRAP_ROOTFS}/${TERMUX_PREFIX}/etc/apt/sources.list.d/"*.list; do
			[ -f "$sources_list" ] || continue
			sed -i -E 's/^deb(-src)?([[:space:]])/# deb\1\2/' "$sources_list"
		done
		unset sources_list
```

Notes for the implementer: the `[ -f ... ] || continue` guard handles both a missing `sources.list` and an unexpanded `*.list` glob when `sources.list.d` does not exist; the sed pattern only touches lines starting with `deb`/`deb-src`, so already-commented lines (e.g. the second Cloudflare-cache line the apt package writes) stay as-is. Do not patch `packages/apt/build.sh`.

- [ ] **Step 5: Syntax-check, validate properties, and re-run the audit**

Run: `bash -n scripts/build-bootstraps.sh scripts/properties.sh`
Expected: exit 0, no output.

Run: `bash -c 'source scripts/properties.sh; echo "$TERMUX__PREFIX"'`
Expected: prints `/data/data/dev.samura/files/usr` and exits 0 (sourcing runs `properties.sh`'s variable validation via `__termux_build_props__validate_variables || exit $?`, so an invalid package name fails here).

Re-run Step 1's audit.
Expected: all checks PASS except `bash depends exact` (Task 2).

- [ ] **Step 6: Commit**

```bash
git add scripts/properties.sh scripts/build-bootstraps.sh docs/superpowers/specs/2026-12-13-bootstrap-opencode-design.md docs/superpowers/plans/2026-12-13-bootstrap-opencode.md
git commit -m "feat(bootstrap): 21-seed OpenCode list, apt shipped without sources"
```

### Task 2: Remove `termux-tools` from bash dependencies

**Files:**
- Modify: `packages/bash/build.sh:8`
- Test: inline Python audit from Task 1, Step 1

**Interfaces:**
- Consumes: Task 1's audit script and expected `TERMUX_PKG_DEPENDS` value.
- Produces: bash deb metadata with `Depends: libandroid-support, libiconv, readline (>= 8.3)` and no `termux-tools`; nothing else in the file changes.

- [ ] **Step 1: Verify the audit still flags bash**

Run Task 1 Step 1's audit.
Expected: only `bash depends exact` FAILs.

- [ ] **Step 2: Edit the dependency line**

In `packages/bash/build.sh:8`, replace:

```bash
TERMUX_PKG_DEPENDS="libandroid-support, libiconv, readline (>= 8.3), termux-tools"
```

with:

```bash
TERMUX_PKG_DEPENDS="libandroid-support, libiconv, readline (>= 8.3)"
```

Do not touch line 9 (`TERMUX_PKG_RECOMMENDS=...`). This patch is load-bearing: without it, building bash drags in termux-tools' whole closure (curl, dialog, gawk, psmisc, termux-am, ...) despite termux-tools not being in the seed list — and that closure includes util-linux, which must instead arrive via the explicit seed entry that guarantees `flock` for the watchdog.

- [ ] **Step 3: Syntax-check, re-run the audit, inspect the diff**

Run: `bash -n packages/bash/build.sh && bash -n scripts/build-bootstraps.sh`
Expected: exit 0, no output.

Re-run Task 1 Step 1's audit.
Expected: all eight checks PASS (exit 0).

Run: `git diff --stat && git diff`
Expected (pre-commit for Task 1 changes if not yet committed, otherwise just this task): only `scripts/properties.sh`, `scripts/build-bootstraps.sh`, and `packages/bash/build.sh` modified as sources; the bash diff is exactly the one-line `TERMUX_PKG_DEPENDS` change; the properties diff is exactly line 467 plus the help-text default in build-bootstraps; the build-bootstraps diff is exactly the package block + sources-disable step — no edits to `BOOTSTRAP_ANDROID10_COMPATIBLE`, `extract_debs`, second-stage generation, or `scripts/bootstrap/termux-bootstrap-second-stage.sh`.

- [ ] **Step 4: Commit**

```bash
git add packages/bash/build.sh
git commit -m "fix(bash): drop termux-tools dependency for minimal bootstrap"
```

### Task 3: Build and audit the bootstrap zip

**Files:**
- No source changes. Produces `bootstrap-aarch64.zip` in the repo root (build artifact, not committed).
- Test: `unzip` listing + sources-content audit below.

**Interfaces:**
- Consumes: Tasks 1-2 committed changes.
- Produces: evidence that the documented build works and the zip contents match the spec; if the host cannot build, a verbatim failure report instead.

- [ ] **Step 1: Run the documented build**

Run: `./scripts/run-docker.sh ./scripts/build-bootstraps.sh --architectures aarch64 -f`
Expected (Docker-capable host): completes with `Finished successfully (aarch64)` and leaves `bootstrap-aarch64.zip` in the repo root. Building the 21 seed packages will auto-pull the full closure (openssl, zlib, pcre2, readline, ncurses, libiconv, libgmp, libc++, libandroid-selinux/glob, libexpat, libcurl + libnghttp2/3, libngtcp2, libssh2, less, dpkg, gpgv, libgcrypt/libgnutls/liblz4, xxhash, xz-utils, libmd, termux-keyring/licenses, python's and util-linux's closures, ...); a long dependency build is expected — do not add any of them to the seed list by hand.
Expected (host without Docker, e.g. this Termux device): fails immediately (e.g. `docker: command not found`); record the exact error for Step 3 and do not claim a build.

- [ ] **Step 2: Audit zip contents (only if Step 1 produced the zip)**

Run:

```bash
unzip -Z1 bootstrap-aarch64.zip > /tmp/bootstrap-listing.txt
for f in bin/bash bin/sh bin/git bin/rg bin/python3 bin/flock bin/apt bin/dpkg etc/tls/cert.pem etc/apt/sources.list var/lib/dpkg/status etc/termux/termux-bootstrap/second-stage/termux-bootstrap-second-stage.sh etc/profile.d/01-termux-bootstrap-second-stage-fallback.sh; do
  grep -qx "$f" /tmp/bootstrap-listing.txt && echo "PRESENT $f" || echo "MISSING $f"
done
grep -qx "bin/termux-info" /tmp/bootstrap-listing.txt && echo "LEAKED bin/termux-info" || echo "ABSENT bin/termux-info"
python3 - <<'PY'
import zipfile
z = zipfile.ZipFile("bootstrap-aarch64.zip")
names = [n.lstrip("./") for n in z.namelist() if n.endswith("etc/apt/sources.list")]
assert names, "etc/apt/sources.list missing from zip"
enabled = [ln for ln in z.read(names[0]).decode().splitlines() if ln.startswith(("deb ", "deb-src ", "deb\t", "deb-src\t"))]
print("SOURCES DISABLED" if not enabled else f"SOURCES ENABLED: {enabled}")
PY
```

Expected: every `PRESENT` line present (`bin/sh` is dash; `bin/rg` is ripgrep's binary; `etc/tls/cert.pem` from ca-certificates; `bin/flock` from util-linux; `bin/python3` from python; `bin/apt`/`bin/dpkg` from apt+dpkg; dpkg status/second-stage/fallback retained by design), `ABSENT bin/termux-info`, and `SOURCES DISABLED`. Extra closure files (e.g. `bin/less`, `lib/libssl.so`, `bin/gpgv`) are expected and are not failures.

**Post-review fix (2026-12-13):** final review found this audit's zip-member presence checks deterministic-fail a good zip — `create_bootstrap_archive` strips symlinks into `SYMLINKS.txt`, so `bin/sh`/`bin/python3` are not zip members — and that column-0-only source patterns miss leading-whitespace and deb822 apt sources. The workflow audit now restores symlinks from `SYMLINKS.txt` into a temp tree and checks presence, `bin/termux-info` absence, and sources (one-line and deb822) on that restored view; the build step's disable loop widened likewise. Covered by a synthetic-zip regression test (RED → GREEN) run during the fix pass.

- [ ] **Step 3: Report**

Report exactly one of: (a) build succeeded and Step 2 audit output verbatim; or (b) build could not run in this environment, with the verbatim error, plus the passing static audits from Tasks 1-2 (audit script + `bash -n` + `git diff` review). Never report (a) without the zip.

- [ ] **Step 4: Commit nothing**

Do not commit `bootstrap-aarch64.zip` or `/tmp/bootstrap-listing.txt`; they are build/test artifacts. If Tasks 1-2 left the tree clean, there is no commit in this task.
