#!/usr/bin/env bash
# Builds deb/rpm packages of age for a single upstream age release tag and
# uploads them as assets of the matching release in this repository.
#
# Idempotent: the release is created if missing and only missing assets are
# built and uploaded.
#
# Environment:
#   SKIP_RELEASE=1    build the packages but skip release creation/upload
#   OUTPUT_DIR=...    copy the built packages into this directory
#   UPSTREAM_BASE     override the download base URL (for testing)

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

AGE_REPO="${AGE_REPO:-FiloSottile/age}"

# shellcheck disable=SC2206  # intentionally word-split
ARCHES=(${ARCHES:-amd64 arm64})

TAG="${1:?usage: package-release.sh <tag>}"
UPSTREAM_BASE="${UPSTREAM_BASE:-https://github.com/${AGE_REPO}/releases/download/${TAG}}"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

log() {
    printf '[%s] %s\n' "${TAG}" "$*"
}

if ! command -v nfpm >/dev/null 2>&1; then
    log "nfpm is required (run scripts/sync.sh or install nfpm first)"
    exit 1
fi
if ! command -v sigsum-verify >/dev/null 2>&1; then
    log "sigsum-verify is required (run scripts/sync.sh or install sigsum.org/sigsum-go/cmd/sigsum-verify@v0.13.1)"
    exit 1
fi

# 1. Download the upstream release tarballs and their Sigsum proofs.
log "downloading upstream artifacts from ${UPSTREAM_BASE}"
for arch in "${ARCHES[@]}"; do
    asset="age-${TAG}-linux-${arch}.tar.gz"
    curl -sfSL -o "${WORK}/${asset}" "${UPSTREAM_BASE}/${asset}"
    curl -sfSL -o "${WORK}/${asset}.proof" "${UPSTREAM_BASE}/${asset}.proof"
done

# 2. Verify the tarballs against the upstream Sigsum proofs before packaging.
for arch in "${ARCHES[@]}"; do
    asset="age-${TAG}-linux-${arch}.tar.gz"
    sigsum-verify \
        -k "${ROOT}/scripts/age-sigsum-key.pub" \
        -P sigsum-generic-2025-1 \
        "${WORK}/${asset}.proof" < "${WORK}/${asset}"
done

# 3. Stage the filesystem tree and build the packages for each architecture.
VERSION="$(printf '%s' "${TAG}" | sed -e 's/^v//' -e 's/-/~/g')"
OUTPUT_DIR="${OUTPUT_DIR:-}"
if [[ -n "${OUTPUT_DIR}" ]]; then
    mkdir -p "${OUTPUT_DIR}"
fi

for arch in "${ARCHES[@]}"; do
    asset="age-${TAG}-linux-${arch}.tar.gz"
    unpack="${WORK}/unpack-${arch}"
    stage="${WORK}/stage-${arch}"

    # The upstream tarball contains a top-level age/ directory.
    mkdir -p "${unpack}"
    tar -xzf "${WORK}/${asset}" -C "${unpack}"

    # Every executable shipped upstream (age, age-keygen, and the
    # age-inspect/age-plugin-* tools when present) goes into /usr/bin, and the
    # upstream LICENSE is installed as the package copyright file.
    mkdir -p "${stage}/pkg/usr/bin" \
             "${stage}/pkg/usr/share/doc/age"
    find "${unpack}/age" -maxdepth 1 -type f ! -name LICENSE \
        -exec install -m 0755 {} "${stage}/pkg/usr/bin/" \;
    cp "${unpack}/age/LICENSE" "${stage}/pkg/usr/share/doc/age/copyright"

    # 4. Build the packages. nfpm expands the NFPM_* variables into nfpm.yaml
    #    and maps architectures per packager (deb: amd64/arm64, rpm: x86_64/aarch64).
    (
        cd "${stage}"
        NFPM_ARCH="${arch}" NFPM_VERSION="${VERSION}" \
            nfpm package -f "${ROOT}/nfpm.yaml" -p deb -t "age-linux-${arch}.deb"
        NFPM_ARCH="${arch}" NFPM_VERSION="${VERSION}" \
            nfpm package -f "${ROOT}/nfpm.yaml" -p rpm -t "age-linux-${arch}.rpm"
    )

    cp "${stage}/age-linux-${arch}.deb" "${stage}/age-linux-${arch}.rpm" "${WORK}/"

    if [[ -n "${OUTPUT_DIR}" ]]; then
        cp "${stage}/age-linux-${arch}.deb" "${stage}/age-linux-${arch}.rpm" "${OUTPUT_DIR}/"
    fi
done

if [[ -n "${SKIP_RELEASE:-}" ]]; then
    if [[ -n "${OUTPUT_DIR}" ]]; then
        log "SKIP_RELEASE set, packages are in ${OUTPUT_DIR}"
    else
        trap - EXIT
        log "SKIP_RELEASE set, packages are in ${WORK}"
    fi
    exit 0
fi

# 5. Create the release if needed, then upload any missing assets.
repo="${GITHUB_REPOSITORY:?GITHUB_REPOSITORY (owner/repo) must be set}"

if ! gh release view "${TAG}" -R "${repo}" >/dev/null 2>&1; then
    default_branch="$(gh repo view "${repo}" --json defaultBranchRef --jq '.defaultBranchRef.name')"
    gh release create "${TAG}" -R "${repo}" \
        --target "${default_branch}" \
        --title "${TAG}" \
        --latest \
        --notes "age deb/rpm packages for age ${TAG}.

Packaged from the unmodified release binaries of ${AGE_REPO} ${TAG}:
https://github.com/${AGE_REPO}/releases/tag/${TAG}

The release tarballs are verified against the upstream Sigsum proofs before
packaging.

Install:

    sudo dpkg -i age-linux-amd64.deb        # Debian/Ubuntu (x86_64)
    sudo dpkg -i age-linux-arm64.deb        # Debian/Ubuntu (aarch64)
    sudo dnf install ./age-linux-amd64.rpm  # Fedora/RHEL (x86_64)
    sudo dnf install ./age-linux-arm64.rpm  # Fedora/RHEL (aarch64)"
fi

existing="$(gh release view "${TAG}" -R "${repo}" --json assets --jq '[.assets[].name] | join(" ")')"

upload=()
for arch in "${ARCHES[@]}"; do
    for ext in deb rpm; do
        asset="age-linux-${arch}.${ext}"
        if [[ " ${existing} " != *" ${asset} "* ]]; then
            upload+=("${asset}")
        fi
    done
done

if ((${#upload[@]} > 0)); then
    log "uploading: ${upload[*]}"
    (
        cd "${WORK}"
        gh release upload "${TAG}" -R "${repo}" "${upload[@]}" --clobber
    )
else
    log "all assets are already present"
fi

log "done"
