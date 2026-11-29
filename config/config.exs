# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

# Operator settings come from the TOML file (AuthmkOAuthProvider.Config),
# not from here. This file only holds build-time settings.
config :authmk_oauth_provider,
  namespace: AuthmkOAuthProvider,
  generators: [timestamp_type: :utc_datetime, binary_id: true],
  # The config file when $AUTHMK_OAUTH_PROVIDER_CONFIG is not set.
  config_path: "/etc/authmk_oauth_provider/config.toml"

# Configure the endpoint
config :authmk_oauth_provider, AuthmkOAuthProviderWeb.Endpoint,
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: AuthmkOAuthProviderWeb.ErrorHTML, json: AuthmkOAuthProviderWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: AuthmkOAuthProvider.PubSub,
  live_view: [signing_salt: "419C1UL+"]

# Configure LiveView
config :phoenix_live_view,
  # the attribute set on all root tags. Used for Phoenix.LiveView.ColocatedCSS.
  root_tag_attribute: "phx-r"

# Configure the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :authmk_oauth_provider, AuthmkOAuthProvider.Mailer, adapter: Swoosh.Adapters.Local

# JavaScript and CSS are built by esbuild and Tailwind from npm, run with
# Bun (assets/package.json); see the assets.* aliases in mix.exs.

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Request parameters in logs: only these are shown, every other value is
# "[FILTERED]", so tokens, codes, passwords, and secrets never reach a log.
config :phoenix,
       :filter_parameters,
       {:keep, ~w(client_id response_type response_mode scope grant_type prompt realm)}

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
