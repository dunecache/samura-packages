#!/usr/bin/env bash
set -euo pipefail

# Repack a pinned Hope2333 opencode-termux bionic .deb into a clean
# versioned zip (bin/opencode + lib/opencode/libopencode-crhandler.so)
# plus SHA256SUMS, for publication as a samura-packages release asset.
# See docs/superpowers/specs/2026-12-13-bionic-opencode-backend-design.md §2.
#
# Inputs (env or positional args, args win):
#   HOPE_TAG        Hope release tag            (e.g. Push261128)
#   OPENCODE_VER    OpenCode version            (e.g. 2.3.2)
#   OUT_DIR         where zip+SHA256SUMS land   (required)
# Optional overrides (local testing / caching):
#   HOPE_DEB_FILE, HOPE_SUMS_FILE   use these local files instead of downloading
#   HOPE_DEB_URL,  HOPE_SUMS_URL    override download URLs
#
# All work happens in a mktemp dir; artifacts are copied to OUT_DIR only
# after every assertion passes. Any failure exits nonzero and leaves
# OUT_DIR untouched.

HOPE_TAG="${1:-${HOPE_TAG:-}}"
OPENCODE_VER="${2:-${OPENCODE_VER:-}}"
OUT_DIR="${3:-${OUT_DIR:-}}"

if [ -z "$HOPE_TAG" ] || [ -z "$OPENCODE_VER" ] || [ -z "$OUT_DIR" ]; then
  echo "usage: $0 <HOPE_TAG> <OPENCODE_VER> <OUT_DIR>  (or set HOPE_TAG/OPENCODE_VER/OUT_DIR env)" >&2
  exit 2
fi

DEB_NAME="opencode_${OPENCODE_VER}_aarch64.deb"
ZIP_NAME="opencode-${OPENCODE_VER}-aarch64.zip"
SHIM_NAME="libopencode-crhandler.so"
SHIM_RUNPATH='$ORIGIN/../lib/opencode'
BASE_URL="https://github.com/Hope2333/opencode-termux/releases/download/${HOPE_TAG}"
DEB_URL="${HOPE_DEB_URL:-${BASE_URL}/${DEB_NAME}}"
SUMS_URL="${HOPE_SUMS_URL:-${BASE_URL}/SHA256SUMS.txt}"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fail() { echo "repack-hope-opencode: FAIL: $*" >&2; exit 1; }

download() { # url dest
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL --retry 3 --retry-delay 5 -o "$2" "$1"
  elif command -v wget >/dev/null 2>&1; then
    wget -q -O "$2" "$1"
  else
    fail "neither curl nor wget available"
  fi
}

echo "== repack Hope ${HOPE_TAG} opencode ${OPENCODE_VER} =="
echo "deb: ${DEB_URL}"
echo "sums: ${SUMS_URL}"

# --- fetch ---------------------------------------------------------------
if [ -n "${HOPE_DEB_FILE:-}" ]; then
  [ -f "$HOPE_DEB_FILE" ] || fail "HOPE_DEB_FILE not found: $HOPE_DEB_FILE"
  cp "$HOPE_DEB_FILE" "$WORK/$DEB_NAME"
else
  download "$DEB_URL" "$WORK/$DEB_NAME" || fail "download failed: $DEB_URL"
fi
if [ -n "${HOPE_SUMS_FILE:-}" ]; then
  [ -f "$HOPE_SUMS_FILE" ] || fail "HOPE_SUMS_FILE not found: $HOPE_SUMS_FILE"
  cp "$HOPE_SUMS_FILE" "$WORK/SHA256SUMS.txt"
else
  download "$SUMS_URL" "$WORK/SHA256SUMS.txt" || fail "download failed: $SUMS_URL"
fi
ls -lh "$WORK/$DEB_NAME" "$WORK/SHA256SUMS.txt"

# --- verify SHA-256 against upstream SHA256SUMS.txt -----------------------
if ! grep -E "^[0-9a-fA-F]+[[:space:]]+\*?${DEB_NAME}\$" "$WORK/SHA256SUMS.txt" >/dev/null; then
  fail "no SHA256SUMS.txt entry for ${DEB_NAME}"
fi
grep -E "^[0-9a-fA-F]+[[:space:]]+\*?${DEB_NAME}\$" "$WORK/SHA256SUMS.txt" > "$WORK/expected.sha256"
# Normalize to a bare-filename line runnable from $WORK.
awk -v name="$DEB_NAME" '{print $1"  "name}' "$WORK/expected.sha256" > "$WORK/check.sha256"
( cd "$WORK" && sha256sum -c check.sha256 ) || fail "SHA-256 mismatch for ${DEB_NAME}"
echo "SHA-256 verified for ${DEB_NAME}"

# --- extract deb -----------------------------------------------------------
EXTRACT="$WORK/extract"
mkdir -p "$EXTRACT"
if command -v dpkg-deb >/dev/null 2>&1; then
  dpkg-deb -x "$WORK/$DEB_NAME" "$EXTRACT" || fail "dpkg-deb -x failed"
else
  command -v ar >/dev/null 2>&1 || fail "neither dpkg-deb nor ar available to extract .deb"
  mkdir -p "$WORK/ar" && ( cd "$WORK/ar" && ar x "$WORK/$DEB_NAME" ) || fail "ar x failed"
  DATA_TAR="$(find "$WORK/ar" -maxdepth 1 -name 'data.tar.*' | head -n1)"
  [ -n "$DATA_TAR" ] || fail "no data.tar.* inside .deb"
  tar -xf "$DATA_TAR" -C "$EXTRACT" || fail "tar xf data.tar failed"
fi

PREFIX_TREE="$EXTRACT/data/data/com.termux/files/usr"
BIN_SRC="$PREFIX_TREE/bin/opencode"
SHIM_SRC="$PREFIX_TREE/lib/opencode/$SHIM_NAME"

# --- assert the extracted layout is exactly the two payload files ---------
[ -d "$PREFIX_TREE" ] || fail "extracted usr tree missing: $PREFIX_TREE"
[ -f "$BIN_SRC" ] || fail "missing payload file: bin/opencode"
SHIM_PRESENT=0
[ -f "$SHIM_SRC" ] && SHIM_PRESENT=1
FOUND_COUNT="$(find "$PREFIX_TREE" -type f | wc -l | tr -d ' ')"
if [ "$FOUND_COUNT" != "2" ] || [ "$SHIM_PRESENT" != "1" ]; then
  echo "unexpected payload layout under $PREFIX_TREE:" >&2
  find "$PREFIX_TREE" -type f >&2 || true
  fail "expected exactly bin/opencode + lib/opencode/${SHIM_NAME} (found ${FOUND_COUNT} file(s), shim_present=${SHIM_PRESENT})"
fi
echo "layout OK: bin/opencode + lib/opencode/${SHIM_NAME}"

# --- assert ELF arch --------------------------------------------------------
if command -v readelf >/dev/null 2>&1; then
  MACHINE="$(readelf -h "$BIN_SRC" 2>/dev/null | grep -i '^  Machine:' || true)"
  case "$MACHINE" in
    *AArch64*|*aarch64*) ;;
    *) fail "binary is not AArch64 ELF (readelf Machine: ${MACHINE:-<unparsed>})" ;;
  esac
elif command -v file >/dev/null 2>&1; then
  DESC="$(file -b "$BIN_SRC")"
  case "$DESC" in
    *"ARM aarch64"*) ;;
    *) fail "binary is not an aarch64 ELF (file: ${DESC})" ;;
  esac
else
  fail "neither readelf nor file available to assert ELF arch"
fi
echo "ELF arch OK (aarch64)"

# --- assert DT_NEEDED / RUNPATH <-> shim relationship -----------------------
NEEDED_SHIM=""
RUNPATH_OK=""
INSPECTED=""
if command -v readelf >/dev/null 2>&1 && readelf -d "$BIN_SRC" >"$WORK/dyn.out" 2>/dev/null && [ -s "$WORK/dyn.out" ]; then
  INSPECTED="readelf"
  grep -Fq "${SHIM_NAME}" "$WORK/dyn.out" && NEEDED_SHIM=1
  grep -Fq "$SHIM_RUNPATH" "$WORK/dyn.out" && RUNPATH_OK=1
fi
# Fall back to strings when readelf found nothing (its -d output varies
# across binutils/LLVM builds; the DT_NEEDED/RUNPATH strings live in
# .dynstr either way). Substring match: exact-line is brittle.
if [ -z "$NEEDED_SHIM" ] && [ -z "$RUNPATH_OK" ] && command -v strings >/dev/null 2>&1 \
    && strings "$BIN_SRC" >"$WORK/strings.out" 2>/dev/null && [ -s "$WORK/strings.out" ]; then
  INSPECTED="${INSPECTED:+$INSPECTED+}strings"
  grep -Fq "${SHIM_NAME}" "$WORK/strings.out" && NEEDED_SHIM=1
  grep -Fq "$SHIM_RUNPATH" "$WORK/strings.out" && RUNPATH_OK=1
fi
[ -n "$INSPECTED" ] || fail "neither readelf -d nor strings could inspect ${BIN_SRC}"
if [ -n "$WORK/dyn.out" ] && [ -s "$WORK/dyn.out" ] && [ -z "$NEEDED_SHIM" ]; then
  echo "note: readelf -d output did not contain ${SHIM_NAME}; first lines:" >&2
  head -n 30 "$WORK/dyn.out" >&2 || true
fi
[ -n "$NEEDED_SHIM" ] || NEEDED_SHIM=0
[ -n "$RUNPATH_OK" ] || RUNPATH_OK=0
if [ "$SHIM_PRESENT" = "1" ]; then
  [ "$NEEDED_SHIM" = "1" ] || fail "shim shipped but DT_NEEDED lacks ${SHIM_NAME}"
  [ "$RUNPATH_OK" = "1" ] || fail "shim shipped but RUNPATH lacks ${SHIM_RUNPATH}"
else
  [ "$NEEDED_SHIM" = "0" ] || fail "no shim shipped but DT_NEEDED needs ${SHIM_NAME}"
  [ "$RUNPATH_OK" = "0" ] || fail "no shim shipped but RUNPATH has ${SHIM_RUNPATH}"
fi
echo "DT_NEEDED/RUNPATH <-> shim assertion OK"

# --- build zip in work dir ---------------------------------------------------
STAGE="$WORK/stage"
mkdir -p "$STAGE/bin" "$STAGE/lib/opencode"
cp "$BIN_SRC" "$STAGE/bin/opencode"
cp "$SHIM_SRC" "$STAGE/lib/opencode/${SHIM_NAME}"
chmod 0755 "$STAGE/bin/opencode"
chmod 0644 "$STAGE/lib/opencode/${SHIM_NAME}"

ZIP_PATH="$WORK/$ZIP_NAME"
if command -v python3 >/dev/null 2>&1; then
  STAGE_DIR="$STAGE" ZIP_PATH="$ZIP_PATH" SHIM_NAME="$SHIM_NAME" python3 - <<'PYEOF' || fail "python3 zip fallback failed"
import os, zipfile
stage = os.environ["STAGE_DIR"]
out = os.environ["ZIP_PATH"]
entries = [("bin/opencode", 0o755), (f"lib/opencode/{os.environ['SHIM_NAME']}", 0o644)]
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    for name, mode in entries:
        info = zipfile.ZipInfo(name, date_time=(1980, 1, 1, 0, 0, 0))
        info.create_system = 3
        info.compress_type = zipfile.ZIP_DEFLATED
        info.external_attr = mode << 16
        with open(os.path.join(stage, name), "rb") as fh:
            z.writestr(info, fh.read())
PYEOF
else
  fail "python3 required to build zip deterministically"
fi

# Verify zip entry names + unix modes before publishing anything.
if command -v python3 >/dev/null 2>&1; then
  ZIP_PATH="$ZIP_PATH" SHIM_NAME="$SHIM_NAME" python3 - <<'PYEOF' || fail "zip entry/mode verification failed"
import os, sys, zipfile
z = zipfile.ZipFile(os.environ["ZIP_PATH"])
names = z.namelist()
expected = {"bin/opencode": 0o755, f"lib/opencode/{os.environ['SHIM_NAME']}": 0o644}
if set(names) != set(expected) or len(names) != len(expected):
    sys.exit(f"bad zip entries: {names}")
for name, mode in expected.items():
    got = (z.getinfo(name).external_attr >> 16) & 0o7777
    if got != mode:
        sys.exit(f"bad mode for {name}: got {oct(got)}, want {oct(mode)}")
print("zip entries+modes OK:", ", ".join(f"{n} ({oct(expected[n])})" for n in sorted(expected)))
PYEOF
fi

# --- checksum, then publish ---------------------------------------------------
( cd "$WORK" && sha256sum "$ZIP_NAME" > SHA256SUMS )
cat "$WORK/SHA256SUMS"

mkdir -p "$OUT_DIR"
cp "$ZIP_PATH" "$OUT_DIR/$ZIP_NAME"
cp "$WORK/SHA256SUMS" "$OUT_DIR/SHA256SUMS"

echo "== summary =="
echo "HOPE_TAG=$HOPE_TAG OPENCODE_VER=$OPENCODE_VER"
echo "published: $OUT_DIR/$ZIP_NAME"
echo "published: $OUT_DIR/SHA256SUMS"
ls -lh "$OUT_DIR/$ZIP_NAME" "$OUT_DIR/SHA256SUMS"
cat "$OUT_DIR/SHA256SUMS"
