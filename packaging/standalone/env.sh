# SPDX-License-Identifier: AGPL-3.0-only
# Sourced by the package's commands (authmk_oauth_provider,
# authmk_oauth_providerctl) before they run the single binary.
#
# The binary runs from the copy the package unpacked in
# /usr/lib/authmk_oauth_provider (at install time, as root), instead of
# unpacking itself into each user's home. Its Erlang runtime needs the
# musl C library at a fixed path in /tmp, which systemd-tmpfiles creates
# at boot (authmk_oauth_provider-runtime.conf). A copy there that another
# user could have planted or can change would run as whoever runs a
# command, so it must belong to root or to this user, be writable by
# nobody else, and be the packaged one.

# Unpacked in $XDG_DATA_HOME/.burrito_ng.
XDG_DATA_HOME=/usr/lib/authmk_oauth_provider
export XDG_DATA_HOME

aop_runtime=/tmp/@MUSL_NAME@

if [ ! -e "$aop_runtime" ] && [ ! -L "$aop_runtime" ]; then
  # Not there (a private /tmp, or tmpfiles has not run): this user's own.
  cp /usr/lib/authmk_oauth_provider/libc-musl.so "$aop_runtime" 2>/dev/null || true
  chmod 0755 "$aop_runtime" 2>/dev/null || true
fi

aop_refuse() {
  echo "authmk_oauth_provider: refusing to run: $aop_runtime $1" >&2
  exit 70
}

[ -L "$aop_runtime" ] && aop_refuse "is a symbolic link"
[ -f "$aop_runtime" ] || aop_refuse "is missing or not a regular file"

aop_owner=$(stat -c %u "$aop_runtime")
if [ "$aop_owner" != 0 ] && [ "$aop_owner" != "$(id -u)" ]; then
  aop_refuse "belongs to another user"
fi

case $(stat -c %A "$aop_runtime") in
  ?????w????|????????w?) aop_refuse "is writable by other users" ;;
esac

if [ "$(sha256sum "$aop_runtime" | cut -d ' ' -f 1)" != "@MUSL_SHA256@" ]; then
  aop_refuse "is not the packaged musl runtime"
fi

unset aop_runtime aop_owner
