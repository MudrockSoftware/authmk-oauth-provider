import Config

# Bootstrapping only. Operator settings (listener, database, secrets, ...)
# come from the TOML file, which AuthmkOAuthProvider.Config reads at boot.

# Releases serve requests; `mix phx.server` sets this itself.
if System.get_env("PHX_SERVER") do
  config :authmk_oauth_provider, AuthmkOAuthProviderWeb.Endpoint, server: true
end
