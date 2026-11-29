import Config

# Bootstrapping only. Operator settings (listener, database, secrets, ...)
# come from the TOML file, which AuthmkOAuthProvider.Config reads at boot.

# Releases serve requests (`bin/authmk_oauth_provider start`); `mix
# phx.server` sets this itself. Commands run with `eval` do not start the
# application, so they never listen.
if config_env() == :prod or System.get_env("PHX_SERVER") do
  config :authmk_oauth_provider, AuthmkOAuthProviderWeb.Endpoint, server: true
end
