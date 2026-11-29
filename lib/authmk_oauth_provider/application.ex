defmodule AuthmkOAuthProvider.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  alias AuthmkOAuthProvider.{Config, Logging, Standalone, TLS}
  alias AuthmkOAuthProviderWeb.{Endpoint, Management}

  @impl true
  def start(_type, _args) do
    case Standalone.command() do
      # The single binary with a command: run it before the VM's own
      # command line would (it would take the command for a script).
      {:run, command} ->
        command.() |> System.halt()

      :server ->
        with {:ok, pid} <- start_server() do
          Standalone.keep_running()
          {:ok, pid}
        end

      nil ->
        start_server()
    end
  end

  # Boot order: config, logging, the database (migrated before anything
  # uses it), authmk and the master realm, then the endpoint and the
  # management listener.
  defp start_server do
    path = Config.path()

    case Config.load(path) do
      {:ok, config} ->
        Config.put(config)
        Logging.configure(config.log)
        configure_endpoint(config)
        AuthmkOAuthProvider.Auth.configure(config)
        start_children(config)

      {:error, errors} ->
        IO.puts(:stderr, "Invalid configuration in #{path}:\n" <> Config.format_errors(errors))
        {:error, :invalid_config}
    end
  end

  defp start_children(config) do
    children =
      [
        AuthmkOAuthProviderWeb.Telemetry,
        {AuthmkOAuthProvider.Repo, config.database},
        AuthmkOAuthProvider.Auth,
        AuthmkOAuthProvider.Realms.Bootstrap,
        {DNSCluster,
         query: Application.get_env(:authmk_oauth_provider, :dns_cluster_query) || :ignore},
        {Phoenix.PubSub, name: AuthmkOAuthProvider.PubSub}
      ] ++
        if(config.https.enabled, do: [{TLS.Reloader, config.https}], else: []) ++
        [Endpoint] ++
        if(config.management.enabled and server?(),
          do: [{Management, config.management}],
          else: []
        )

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
        http: config.http.enabled && [ip: config.http.ip, port: config.http.port],
        https: config.https.enabled && https(config.https),
        secret_key_base: Config.Secret.value(config.server.secret_key_base)
      )

    Application.put_env(:authmk_oauth_provider, Endpoint, settings)
  end

  # The files are read by path, so TLS.Reloader can make new connections
  # use renewed ones.
  defp https(https) do
    [
      ip: https.ip,
      port: https.port,
      certfile: https.certificate_file,
      keyfile: https.key_file,
      cipher_suite: :strong
    ]
  end

  # The management listener runs with the endpoint's server, so it is
  # off in tests and in `mix` tasks.
  defp server? do
    Application.get_env(:authmk_oauth_provider, Endpoint, [])[:server] == true or
      Application.get_env(:phoenix, :serve_endpoints, false)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    Endpoint.config_change(changed, removed)
    :ok
  end
end
