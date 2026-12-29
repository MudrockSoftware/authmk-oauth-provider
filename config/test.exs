import Config

# The test config file: test.toml (SQLite), or test.postgres.toml /
# test.mysql.toml with TEST_DATABASE=postgres or mysql (servers in
# compose.yml). Tests that use the database start a database of their own
# on the same adapter (AuthmkOAuthProvider.DataCase).
config_file =
  case System.get_env("TEST_DATABASE", "sqlite") do
    "sqlite" -> "test.toml"
    "postgres" -> "test.postgres.toml"
    "mysql" -> "test.mysql.toml"
    other -> raise "TEST_DATABASE must be sqlite, postgres, or mysql, not #{inspect(other)}"
  end

config :authmk_oauth_provider, config_path: Path.expand(config_file, __DIR__)

# We don't run a server during test.
config :authmk_oauth_provider, AuthmkOAuthProviderWeb.Endpoint, server: false

# Emails go to the test process, whatever [email] says.
config :authmk_oauth_provider, AuthmkOAuthProvider.Mailer, adapter: Swoosh.Adapters.Test

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true

# authmk in tests: side work (emails) in the test process, no rate limits
# (their counters are shared by every test), outbound HTTP answered by
# Req.Test stubs, and cheap password hashing.
config :authmk_oauth_provider, AuthmkOAuthProvider.Auth,
  background: :inline,
  rate_limit: [enabled: false],
  advanced: [http_options: [plug: {Req.Test, AuthmkOAuthProvider.Auth}]]

config :argon2_elixir, t_cost: 1, m_cost: 8

# LiveViews under test use their test's database (Repo.inherit_dynamic_repo/0).
config :authmk_oauth_provider, inherit_dynamic_repo: true
