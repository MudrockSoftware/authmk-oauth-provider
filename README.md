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

Before sending a change:

```sh
mise exec -- mix lint
mise exec -- mix test
```

## License

GNU Affero General Public License v3.0; see [LICENSE](LICENSE).
