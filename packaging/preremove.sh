#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-only
# Before removing the package. The database and the config are kept.
set -e
if [ -d /run/systemd/system ]; then
  case "$1" in
    remove|0) systemctl disable --now authmk_oauth_provider.service || true ;;
  esac
fi
