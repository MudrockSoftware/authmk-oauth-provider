#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-only
# After installing or upgrading the package: the user, the directories,
# and a secret_key_base the first time.
set -e
if command -v systemd-sysusers >/dev/null 2>&1; then
  systemd-sysusers /usr/lib/sysusers.d/authmk_oauth_provider.conf
fi
if command -v systemd-tmpfiles >/dev/null 2>&1; then
  systemd-tmpfiles --create /usr/lib/tmpfiles.d/authmk_oauth_provider.conf
fi

secret=/etc/authmk_oauth_provider/secret_key_base
if [ ! -e "$secret" ]; then
  (umask 0277 && head -c 64 /dev/urandom | base64 -w0 > "$secret")
  chgrp authmk_oauth_provider "$secret" 2>/dev/null || true
  chmod 0440 "$secret"
fi
chgrp authmk_oauth_provider /etc/authmk_oauth_provider/config.toml 2>/dev/null || true

if [ -d /run/systemd/system ]; then
  systemctl daemon-reload || true
  # An upgrade: restart a running server on the new release.
  systemctl try-restart authmk_oauth_provider.service || true
fi
