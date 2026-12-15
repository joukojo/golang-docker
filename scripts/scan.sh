#!/usr/bin/env bash
set -euo pipefail

layout=${1:?OCI layout directory}
arch=${2:?architecture}
out=${3:?report directory}
mkdir -p "$out"
jq -e --arg arch "$arch" '
  select(.manifests | length == 1) | .manifests[0]
  | select(.mediaType == "application/vnd.oci.image.manifest.v1+json")
  | select(.digest | test("^sha256:[a-f0-9]{64}$"))
  | {digest, size, mediaType, platform: {os:"linux", architecture:$arch}}
' "$layout/index.json" > "$out/descriptor.json"
digest=$(jq -r .digest "$out/descriptor.json")
regctl image inspect "ocidir://$layout@$digest" --format raw-body |
    jq -e --arg arch "$arch" '.os == "linux" and .architecture == $arch'

# A clean cache forces a database refresh before each gate.
cache=$(mktemp -d)
trap 'rm -rf "$cache"' EXIT
image=(trivy image --cache-dir "$cache" --platform "linux/$arch" --input "$layout")
"${image[@]}" --format cyclonedx --output "$out/sbom.json"
jq -e '.bomFormat == "CycloneDX" and (.components | length > 0)' "$out/sbom.json"

trivy image --cache-dir "$cache" --download-db-only
"${image[@]}" --skip-db-update --scanners vuln \
    --pkg-types os,library --format json --output "$out/scan.json"
jq -e '
  .SchemaVersion == 2 and
  any(.Results[]; .Type == "debian") and
  any(.Results[]; .Type == "gobinary") and
  all(.Results[].Vulnerabilities[]?; (.Severity | type == "string") and .Severity != "CRITICAL")
' "$out/scan.json" || {
    echo "Critical vulnerability or incomplete scan for linux/$arch. See scan.json." >&2
    jq -r '.Results[].Vulnerabilities[]? | select(.Severity == "CRITICAL") |
      [.VulnerabilityID, .PkgName, .InstalledVersion, (.FixedVersion // "no fix listed")] | @tsv' "$out/scan.json" >&2
    exit 1
}
