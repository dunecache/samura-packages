#!/usr/bin/env bash
# publish-manifest.sh — merge one component entry into the fixed-channel
# update manifest and publish it to the `samura-updates-latest` release.
#
# The app fetches manifest.json from that release at startup (#13) to
# learn the newest OpenCode/bootstrap builds without an APK update.
# Component entries: {version, url, sha256, size}.
#
# Env (all required):
#   COMPONENT     opencode | bootstrap
#   VERSION       component version string (e.g. 2.3.2, bootstrap-dev.samura-1)
#   COMPONENT_URL https download URL of the component artifact
#   SHA256        hex sha256 of the artifact (64 chars)
#   SIZE          artifact size in bytes (positive integer)
# Optional:
#   MANIFEST_REPO owner/repo to publish to (default: $GITHUB_REPOSITORY)
#   GH_TOKEN      gh auth token (CI provides via secrets.GITHUB_TOKEN)
#
# Failure policy: a corrupt existing manifest fails loudly instead of
# being silently regenerated (which would drop the other component).
set -euo pipefail

: "${COMPONENT:?COMPONENT required}"
: "${VERSION:?VERSION required}"
: "${COMPONENT_URL:?COMPONENT_URL required}"
: "${SHA256:?SHA256 required}"
: "${SIZE:?SIZE required}"
case "$COMPONENT" in
  opencode|bootstrap) ;;
  *) echo "publish-manifest: unknown COMPONENT $COMPONENT" >&2; exit 2 ;;
esac
[[ "$SHA256" =~ ^[0-9a-f]{64}$ ]] || { echo "publish-manifest: SHA256 must be 64 hex chars" >&2; exit 2; }
[[ "$SIZE" =~ ^[0-9]+$ ]] && [ "$SIZE" -gt 0 ] || { echo "publish-manifest: SIZE must be a positive integer" >&2; exit 2; }
case "$COMPONENT_URL" in
  https://*) ;;
  *) echo "publish-manifest: COMPONENT_URL must be https" >&2; exit 2 ;;
esac
command -v gh >/dev/null 2>&1 || { echo "publish-manifest: gh not found" >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "publish-manifest: python3 not found" >&2; exit 2; }

REPO="${MANIFEST_REPO:-${GITHUB_REPOSITORY:?MANIFEST_REPO or GITHUB_REPOSITORY required}}"
TAG="samura-updates-latest"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# Download the current manifest if the channel release exists.
if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
  gh release download "$TAG" --repo "$REPO" --pattern manifest.json --dir "$WORK" >/dev/null
fi

python3 - "$WORK" "$COMPONENT" "$VERSION" "$COMPONENT_URL" "$SHA256" "$SIZE" <<'PYEOF'
import json, os, sys
work, comp, version, url, sha, size = sys.argv[1:7]
path = os.path.join(work, "manifest.json")
if os.path.exists(path):
    with open(path) as f:
        manifest = json.load(f)  # corrupt JSON raises -> fail loudly
    if not isinstance(manifest, dict) or not isinstance(manifest.get("components"), dict):
        sys.exit("publish-manifest: existing manifest has unexpected shape")
else:
    manifest = {"version": 1, "components": {}}
manifest["version"] = 1
manifest["components"][comp] = {
    "version": version,
    "url": url,
    "sha256": sha,
    "size": int(size),
}
tmp = path + ".tmp"
with open(tmp, "w") as f:
    json.dump(manifest, f, indent=2, sort_keys=True)
    f.write("\n")
os.replace(tmp, path)
print(f"manifest: {comp} -> {version} sha256={sha} size={size}")
PYEOF

if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
  gh release upload "$TAG" "$WORK/manifest.json" --clobber --repo "$REPO"
else
  gh release create "$TAG" "$WORK/manifest.json" --repo "$REPO" \\
    --title "Samura update manifest (latest channel)" \\
    --notes "Fixed-channel manifest.json consumed by samura-app self-update (#12). Do not delete; component releases are tagged separately."
fi
echo "manifest published: https://github.com/$REPO/releases/download/$TAG/manifest.json"
