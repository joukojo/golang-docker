#!/usr/bin/env bash
set -euo pipefail

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export PATH="$tmp:$PATH"
repo="ocidir://$tmp/registry"
for arch in amd64 arm64; do
    regctl image create "ocidir://$tmp/$arch/image:test" --platform "linux/$arch"
done

# Stub only the scanner. Real OCI manifests exercise digest promotion.
cat > "$tmp/trivy" <<'STUB'
#!/usr/bin/env bash
set -eu
case "$*" in
    *--download-db-only*) test "$failure" != database; exit ;;
    *cyclonedx*) test "$failure" != sbom
        echo '{"bomFormat":"CycloneDX","components":[{}]}' > "${!#}" ;;
    *) test "$failure" != scanner
        if [[ "$failure" == malformed ]]; then echo '{}' > "${!#}"; exit; fi
        severity=HIGH
        if [[ "$failure" == critical ]]; then severity=CRITICAL; fi
        echo '{"SchemaVersion":2,"Results":[{"Type":"debian"},{"Type":"gobinary","Vulnerabilities":[{"Severity":"'"$severity"'"}]}]}' > "${!#}" ;;
esac
STUB
chmod +x "$tmp/trivy"

gate() {
    local arch
    for arch in amd64 arm64; do
        export failure=none
        if [[ "$arch" == "$1" ]]; then failure=$2; fi
        bash scripts/scan.sh "$tmp/$arch/image" "$arch" "$tmp/$arch" || return 1
    done
    bash scripts/publish.sh "$repo" "$repo:test" "$tmp"
}

for arch in amd64 arm64; do
    for error in critical scanner database sbom malformed; do
        if gate "$arch" "$error" > "$tmp/log" 2>&1 || [[ -e "$tmp/registry/index.json" ]]; then
            echo "Gate failed to block $arch $error" >&2
            exit 1
        fi
    done
done
gate none none
# A missing scanned manifest must block any additional tag.
mv "$tmp/arm64/image" "$tmp/arm64/missing"
if bash scripts/publish.sh "$repo" "$repo:unexpected" "$tmp" > "$tmp/log" 2>&1; then
    echo "Missing manifest accepted" >&2
    exit 1
fi
regctl manifest get "$repo:test" --format raw-body |
    jq -e --slurpfile amd "$tmp/amd64/descriptor.json" --slurpfile arm "$tmp/arm64/descriptor.json" \
      '.manifests == [$amd[0], $arm[0]]'
