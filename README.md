# authmk OAuth provider

An OAuth 2.1 and OpenID Connect identity provider built on
[authmk](https://github.com/MudrockSoftware/authmk). It is in early
development; see [ROADMAP.md](ROADMAP.md) for the plan.

## Development

Erlang, Elixir, and Bun are pinned in `mise.toml`; run everything through
mise.

```sh
mise install
mise exec -- mix setup        # Elixir deps, npm packages (Bun), assets
mise exec -- mix phx.server   # http://localhost:4000
```

The server reads its settings from one TOML file: `config/dev.toml` in
development. `config.example.toml` lists every key. The database (SQLite by
default; PostgreSQL and MySQL are also supported) is created and migrated
at startup.

Before sending a change (`mix setup` also installs a git pre-commit hook
that runs the lint):

```sh
mise exec -- mix lint
mise exec -- mix test
```

The tests run on SQLite. To run them on PostgreSQL and MySQL too:

```sh
podman compose up -d          # or docker compose
TEST_DATABASE=postgres mise exec -- mix test
TEST_DATABASE=mysql mise exec -- mix test
podman compose down
```

## Running it

The server and its admin CLI ship as:

- **A single binary** for Linux (x86_64 and aarch64), with `.deb` and
  `.rpm` packages, made with Burrito NG. It carries its own Erlang runtime
  and needs nothing from the system but CA certificates.

  ```sh
  mise exec -- mix build.release.x86       # or build.release.aarch64; needs podman or docker
  ./release/authmk_oauth_provider-0.1.0-linux-x86_64          # the server
  ./release/authmk_oauth_provider-0.1.0-linux-x86_64 ctl help # the admin CLI
  ```

- **A container image**: `podman build -t authmk-oauth-provider -f Containerfile .`
  (see the comments at the top of `Containerfile`).
- **A release** for `/opt`: `scripts/package.sh` builds the tarball and,
  with nfpm installed, `.deb` and `.rpm` packages with a systemd unit.

The admin CLI, `authmk_oauth_providerctl`, works with the server stopped:

```sh
authmk_oauth_providerctl config check     # validate the config file
authmk_oauth_providerctl config show      # every setting, secrets redacted
authmk_oauth_providerctl migrate          # apply pending migrations
authmk_oauth_providerctl health           # is the running server ready?
```

The first admin of the admin console (`/admin`) is made with
`authmk_oauth_providerctl admin create EMAIL`. In a terminal it asks for the
password twice, without showing it; scripts can pipe it to standard input or
pass `--password-file PATH`. In development the CLI is `mix ctl`:

```sh
mise exec -- mix ctl admin create you@example.com
```

authmk's own `mix authmk.create_admin` doesn't make console admins: they must
be members of the `master` realm, which only `admin create` arranges.

Health checks (`/health/live`, `/health/ready`) and Prometheus metrics
(`/metrics`) are on a separate management listener, `127.0.0.1:9000` by
default. See [docs/security.md](docs/security.md) for the security model and
[SECURITY.md](SECURITY.md) to report a vulnerability.

## License

GNU Affero General Public License v3.0; see [LICENSE](LICENSE).
