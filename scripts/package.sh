#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-only
# Builds the assets, the release tarball and, with nfpm installed, the
# .deb and .rpm packages, into dist/. Run it on the distribution release
# the packages are for: the release bundles the Erlang runtime built here.
#
#   scripts/package.sh
set -eu
cd "$(dirname "$0")/.."

VERSION=$(grep -m1 'version:' mix.exs | sed 's/.*"\(.*\)".*/\1/')
ARCH=$(uname -m)
case "$ARCH" in
  x86_64) DEB_ARCH=amd64 ;;
  aarch64) DEB_ARCH=arm64 ;;
  *) DEB_ARCH=$ARCH ;;
esac

export MIX_ENV=prod
mise exec -- mix deps.get --only prod
mise exec -- mix compile
mise exec -- mix assets.setup
mise exec -- mix assets.deploy
mise exec -- mix release --overwrite

mkdir -p dist
cp "_build/prod/authmk_oauth_provider-$VERSION.tar.gz" \
  "dist/authmk_oauth_provider-$VERSION-linux-$ARCH.tar.gz"

if command -v nfpm >/dev/null 2>&1; then
  # nfpm expands variables in version and arch, not in file paths.
  config=$(mktemp)
  sed "s|\${RELEASE_DIR}|$PWD/_build/prod/rel/authmk_oauth_provider|" packaging/nfpm.yaml > "$config"
  export VERSION
  ARCH=$DEB_ARCH nfpm package --config "$config" --packager deb --target dist/
  ARCH=$ARCH nfpm package --config "$config" --packager rpm --target dist/
  rm -f "$config"
else
  echo "nfpm not found: built the tarball only" >&2
fi

ls -l dist
