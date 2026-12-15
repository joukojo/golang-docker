#!/usr/bin/env bash
set -euo pipefail

repo=${1:?target repository}
tags=${2:?newline-separated full image tags}
root=${3:?directory of verified artifacts}
index=$(mktemp)
trap 'rm -f "$index"' EXIT

# Check both platform descriptors before uploading anything.
for arch in amd64 arm64; do
    dir="$root/$arch"
    digest=$(jq -er --arg arch "$arch" '
      select(.platform == {os:"linux", architecture:$arch})
      | .digest | select(test("^sha256:[a-f0-9]{64}$"))
    ' "$dir/descriptor.json")
    test "$(regctl image digest "ocidir://$dir/image@$digest")" = "$digest"
done

jq -n '{schemaVersion:2, mediaType:"application/vnd.oci.image.index.v1+json",
    manifests:[inputs]}' "$root/amd64/descriptor.json" "$root/arm64/descriptor.json" > "$index"
for arch in amd64 arm64; do
    dir="$root/$arch"
    digest=$(jq -r .digest "$dir/descriptor.json")
    regctl image copy "ocidir://$dir/image@$digest" "$repo@$digest" >&2
    test "$(regctl image digest "$repo@$digest")" = "$digest"
done

expected="sha256:$(shasum -a 256 "$index" | cut -d' ' -f1)"
while IFS= read -r tag; do
    [[ "$tag" == "$repo:"?* ]]
    regctl manifest put --content-type application/vnd.oci.image.index.v1+json "$tag" < "$index" >&2
    test "$(regctl image digest "$tag")" = "$expected"
done <<< "$tags"
echo "$expected"
