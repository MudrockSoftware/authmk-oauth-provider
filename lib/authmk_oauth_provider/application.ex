defmodule AuthmkOAuthProvider.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  alias AuthmkOAuthProvider.Config
  alias AuthmkOAuthProviderWeb.Endpoint

  # Boot order: config, logging, the database (migrated before anything
  # uses it), then the endpoint.
  @impl true
  def start(_type, _args) do
    path = Config.path()

    case Config.load(path) do
      {:ok, config} ->
        Config.put(config)
        Logger.configure(level: config.log.level)
        configure_endpoint(config)
        start_children(config)

      {:error, errors} ->
        IO.puts(:stderr, "Invalid configuration in #{path}:\n" <> Config.format_errors(errors))
        {:error, :invalid_config}
    end
  end

  defp start_children(config) do
    children = [
      AuthmkOAuthProviderWeb.Telemetry,
      {AuthmkOAuthProvider.Repo, config.database},
      {DNSCluster,
       query: Application.get_env(:authmk_oauth_provider, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: AuthmkOAuthProvider.PubSub},
      Endpoint
    ]

    opts = [strategy: :one_for_one, name: AuthmkOAuthProvider.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # The endpoint reads its settings from the application environment when
  # it starts; the operator's settings come from the TOML file.
  defp configure_endpoint(config) do
    url = URI.parse(config.server.public_url)

    settings =
      :authmk_oauth_provider
      |> Application.get_env(Endpoint, [])
      |> Keyword.merge(
        url: [scheme: url.scheme, host: url.host, port: url.port, path: url.path || "/"],
        http: [ip: config.http.ip, port: config.http.port],
        secret_key_base: Config.Secret.value(config.server.secret_key_base)
      )

    Application.put_env(:authmk_oauth_provider, Endpoint, settings)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    Endpoint.config_change(changed, removed)
    :ok
  end
end
