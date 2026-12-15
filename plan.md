# #6 — Upgrade Go and gate multi-platform image publication

Issue: https://github.com/joukojo/golang-docker/issues/6
Branch: feature/6-go-image-security
Base: origin/develop at 58e577ba60b7efaf05c840e463669faa7f17e155

## Problem and scope

CI rebuilds images after smoke tests. Build each platform once and promote only verified images. Preserve existing tag rules, release validation and the non-root runtime. Leave the original worktree untouched.

## Acceptance criteria and validation

| Criterion | Implementation | Validation |
| --- | --- | --- |
| Go 1.27.5 on Trixie | Inspect the official manifest, update Dockerfile, workflow and Readme.md | Verify linux/amd64 and linux/arm64 availability and run scripts/smoke-test.sh on each for Go version, gopher and tools |
| Current Debian packages | Use dist-upgrade -y after apt-get update and force fresh pulls and uncached package steps | In disposable root containers refresh indexes and simulate dist-upgrade, requiring zero pending upgrades |
| SBOM and reports | Generate CycloneDX JSON per platform with Trivy, save digest and platform metadata and upload available reports even on failure | Check JSON, component inventory, matching digest and artifact retention on failed scans |
| Critical gate on PR, nightly and release builds | Refresh vulnerability data, scan Debian and Go components, include unfixed CRITICAL findings, fail on any finding or tool error | Exercise critical findings on either platform, missing or invalid reports, SBOM, database and scanner errors |
| Publish only verified digests | Require both matrix results before tagging or creating a GitHub release | Test blocked publication with simulated failures and verify successful index child digests against scanned digests in a disposable registry |

## Approach

1. Update the image and smoke checks. Keep release ancestry checks and compute labels before building.
2. In .github/workflows/docker.yml export each build as an OCI archive. Use digest-preserving copies for scanning and publishing. Run smoke checks on the corresponding local image. Keep both matrix jobs running when one fails.
3. Add shell scripts and fixtures for the gate and promotion checks. Retain diagnostics with always-run uploads. Keep registry credentials out of PR jobs.
4. Transfer verified archives to the publish job, recheck digests, assemble and verify the multi-platform index before applying nightly, version or latest tags. Pass the index digest to the existing release script. Document the workflow and run shell syntax checks, workflow lint, gate tests and both platform builds.

## Checklist

- [x] Obtain explicit user approval of this completed plan before implementation.
- [x] Implement the acceptance criteria.
- [x] Add regression and failure tests.
- [x] Run required checks and review the diff.
- [ ] Commit, push, and verify the PR against develop.
- [ ] Verify the implementation comment on the issue.

## Validation results

- `docker buildx imagetools inspect golang:1.27.5-trixie` resolved the official index. Both platform builds selected that index.
- `actionlint .github/workflows/docker.yml`, `for f in scripts/*.sh; do bash -n "$f" || exit; done` and `sh -n scripts/smoke-test.sh` passed.
- `bash scripts/test-gate.sh` passed with regctl v0.12.0. Simulated critical findings, scanner, SBOM, database and report errors blocked both architectures. Missing manifests blocked promotion. A temporary localhost registry also returned the expected index and child digests with synthetic images.
- For each architecture, local checks use the commands below with a temporary output directory. CI exports the unpacked OCI layout directly. Local Docker Desktop required the docker-container builder.

```bash
docker buildx build --builder multiarch-builder --pull --no-cache --platform linux/$arch --provenance=false --output type=oci,dest=$out/$arch.tar .
mkdir -p "$out/$arch/image"
tar xf "$out/$arch.tar" -C "$out/$arch/image"
digest=$(jq -er '.manifests[0].digest' "$out/$arch/image/index.json")
regctl image export --name go6-local:$arch "ocidir://$out/$arch/image@$digest" | docker load
sh scripts/smoke-test.sh go6-local:$arch linux/$arch
bash scripts/scan.sh "$out/$arch/image" "$arch" "$out/$arch"
```

AMD64 and ARM64 passed the build, smoke tests, APT simulation and CycloneDX generation. Trivy v0.77.0 blocked both images on three critical findings with no listed fix despite zero pending APT upgrades. The findings were CVE-2026-143060 and CVE-2026-145924 in linux-libc-dev and CVE-2026-60002 in openssh-client. No finding was suppressed. GitHub CI has not run yet.

## Discoveries and blockers

Archive transfers increase CI time and storage. Registry format conversion can change digests, so reject mismatches. Unfixed critical findings or unavailable databases will block publication. Scans cover known findings at scan time.
