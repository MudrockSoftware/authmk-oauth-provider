# SPDX-License-Identifier: AGPL-3.0-only
# Container image.
#
#   podman build -t authmk-oauth-provider -f Containerfile .
#   podman run -d --name idp -p 4000:4000 \
#     -e SECRET_KEY_BASE="$(openssl rand -base64 64)" \
#     -v idp-data:/var/lib/authmk_oauth_provider authmk-oauth-provider
#   podman exec idp authmk_oauth_providerctl health
#
# The config is packaging/container.toml; mount your own over
# /etc/authmk_oauth_provider/config.toml. Logs go to standard output as
# JSON. Port 9000 (health and metrics) is for the container runtime and
# monitoring only: do not publish it to the internet.

ARG ELIXIR_VERSION=1.20.4
ARG OTP_VERSION=29.1.2
ARG DEBIAN_VERSION=trixie-20261027-slim
ARG BUN_VERSION=1.5.0

FROM docker.io/oven/bun:${BUN_VERSION} AS bun

FROM docker.io/hexpm/elixir:${ELIXIR_VERSION}-erlang-${OTP_VERSION}-debian-${DEBIAN_VERSION} AS build

RUN apt-get update \
 && apt-get install -y --no-install-recommends build-essential git ca-certificates \
 && rm -rf /var/lib/apt/lists/*

COPY --from=bun /usr/local/bin/bun /usr/local/bin/bun

WORKDIR /build
ENV MIX_ENV=prod
RUN mix local.hex --force && mix local.rebar --force

COPY mix.exs mix.lock ./
RUN mix deps.get --only prod && mix deps.compile

COPY config config
COPY lib lib
COPY priv priv
COPY rel rel
COPY assets assets
COPY config.example.toml ./
RUN mix compile \
 && mix assets.setup \
 && mix assets.deploy \
 && mix release

FROM docker.io/library/debian:trixie-slim

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      libssl3t64 libtinfo6 libstdc++6 ca-certificates tzdata \
 && rm -rf /var/lib/apt/lists/* \
 && groupadd --system authmk_oauth_provider \
 && useradd --system --gid authmk_oauth_provider --home-dir /var/lib/authmk_oauth_provider \
      --shell /usr/sbin/nologin authmk_oauth_provider \
 && install -d -o authmk_oauth_provider -g authmk_oauth_provider -m 0750 /var/lib/authmk_oauth_provider \
 && install -d -o root -g authmk_oauth_provider -m 0750 /etc/authmk_oauth_provider

COPY --from=build /build/_build/prod/rel/authmk_oauth_provider /opt/authmk_oauth_provider
COPY --chown=root:authmk_oauth_provider --chmod=0640 packaging/container.toml /etc/authmk_oauth_provider/config.toml

RUN ln -s /opt/authmk_oauth_provider/bin/authmk_oauth_providerctl /usr/local/bin/authmk_oauth_providerctl

ENV AUTHMK_OAUTH_PROVIDER_CONFIG=/etc/authmk_oauth_provider/config.toml \
    RELEASE_DISTRIBUTION=none \
    HOME=/var/lib/authmk_oauth_provider \
    LANG=C.UTF-8

USER authmk_oauth_provider
VOLUME ["/var/lib/authmk_oauth_provider"]
EXPOSE 4000 9000

HEALTHCHECK --interval=30s --timeout=10s --start-period=30s \
  CMD ["/opt/authmk_oauth_provider/bin/authmk_oauth_providerctl", "health"]

STOPSIGNAL SIGTERM
CMD ["/opt/authmk_oauth_provider/bin/authmk_oauth_provider", "start"]
