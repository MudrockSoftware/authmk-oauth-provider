#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-only
# After removing the package (or the old one, on an upgrade). The
# database and the config are kept.
set -e
case "$1" in
  remove|purge|0)
    rm -rf /usr/lib/authmk_oauth_provider/.burrito_ng
    rmdir /usr/lib/authmk_oauth_provider 2>/dev/null || true
    ;;
esac
