# age-linux-packages

Automatically packaged [age](https://github.com/FiloSottile/age) deb and rpm
packages for [stable age releases](https://github.com/FiloSottile/age/releases).

The packages wrap the **unmodified official release binaries**: no compilation
happens here. The `age-v<tag>-linux-<arch>.tar.gz` assets of an upstream
release are downloaded, verified against the upstream Sigsum proof
(`.tar.gz.proof`), and packaged with
[nfpm](https://github.com/goreleaser/nfpm).

## Install

```sh
# Debian/Ubuntu (x86_64)
sudo dpkg -i age-linux-amd64.deb

# Debian/Ubuntu (aarch64)
sudo dpkg -i age-linux-arm64.deb

# Fedora/RHEL (x86_64)
sudo dnf install ./age-linux-amd64.rpm

# Fedora/RHEL (aarch64)
sudo dnf install ./age-linux-arm64.rpm
```

The packages install `age`, `age-keygen` and, for releases where upstream ships
them, the auxiliary tools (`age-inspect`, `age-plugin-batchpass`,
`age-plugin-pq`, `age-plugin-tag`, `age-plugin-tagpq`) into `/usr/bin`. The
upstream BSD-3-Clause license is installed at
`/usr/share/doc/age/copyright`.

## Verification

Every release here links back to the upstream age release it was built from.
The release tarballs are verified against the Sigsum proofs published by the
age project before packaging.

To verify a package against upstream yourself:

```sh
# verify the upstream tarball with the age Sigsum key
go install sigsum.org/sigsum-go/cmd/sigsum-verify@v0.13.1
curl -sLO https://github.com/FiloSottile/age/releases/download/v1.4.0/age-v1.4.0-linux-amd64.tar.gz
curl -sLO https://github.com/FiloSottile/age/releases/download/v1.4.0/age-v1.4.0-linux-amd64.tar.gz.proof
sigsum-verify -k scripts/age-sigsum-key.pub -P sigsum-generic-2025-1 \
    age-v1.4.0-linux-amd64.tar.gz.proof < age-v1.4.0-linux-amd64.tar.gz

# compare the binaries inside the package with the upstream tarball
dpkg-deb -x age-linux-amd64.deb pkgroot
mkdir -p upstream
tar -xzf age-v1.4.0-linux-amd64.tar.gz -C upstream
sha256sum pkgroot/usr/bin/age upstream/age/age
```

## Limitations

- Only stable `v1.*` releases `>= v1.2.0` are packaged (Sigsum proofs are
  available from v1.2.0 onwards); adjust `MIN_VERSION` and the tag filter in
  `scripts/sync.sh` to change the scope.
- Only `amd64` and `arm64` are packaged; adjust `ARCHES` in the scripts to
  change the set.
- The packages are not GPG-signed; the upstream tarballs are verified against
  the age project's Sigsum proofs before packaging.

## License

The packaging code in this repository is MPL-2.0; `age` and its binaries are
(c) The age Authors, BSD-3-Clause, distributed here unmodified.

## How it works

- A scheduled workflow runs every 3 days.
- It lists upstream age releases that are stable (no drafts, no
  pre-releases), are `v1.*`, and are `>= v1.2.0` (see `MIN_VERSION` in
  `scripts/sync.sh`).
- For every tag that this repository does not already have a complete release
  for, it builds the packages and publishes a release with the **same tag**
  here, attaching:
  - `age-linux-amd64.deb`, `age-linux-amd64.rpm`
  - `age-linux-arm64.deb`, `age-linux-arm64.rpm`
- Each package contains the upstream executables and the license text. Version
  metadata is the upstream tag (`v1.4.0` becomes `1.4.0`).

The run is idempotent per release *and per asset*: re-runs only ever build and
upload what is missing, so interrupted backfills resume on the next run.

## Manual triggers

The workflow also supports `workflow_dispatch`:

- `tag`: build exactly one upstream tag (e.g. `v1.4.0`), skipping detection.
- `max-releases`: process at most N releases in this run.

To build packages locally without creating a GitHub release, install `nfpm`
and `sigsum-verify` (see `scripts/sync.sh` for the pinned versions), then run:

```sh
SKIP_RELEASE=1 OUTPUT_DIR=./dist ./scripts/package-release.sh v1.4.0
```
