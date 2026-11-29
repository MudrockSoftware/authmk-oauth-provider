defmodule AuthmkOAuthProvider.Config do
  @moduledoc """
  The server's configuration: one TOML file, read and validated at boot.

  The file is `$AUTHMK_OAUTH_PROVIDER_CONFIG` if that is set, otherwise the
  application's `:config_path` (set per environment in `config/*.exs`).
  `config.example.toml` lists every key with its default.

  Every problem is reported with its key path, for example
  `database.pool_size: expected an integer from 1 to 1000, got 0`.
  Secrets can be given inline, as a file (`*_file`), or as an environment
  variable (`*_env`); see `AuthmkOAuthProvider.Config.Secret`.

  Realm settings (clients, roles, branding, ...) are not here: they live in
  the database.
  """

  alias AuthmkOAuthProvider.Config.{Error, Schema, Secret}

  @env_var "AUTHMK_OAUTH_PROVIDER_CONFIG"

  @type t :: %{
          server: %{public_url: String.t(), secret_key_base: Secret.t()},
          http: %{ip: :inet.ip_address(), port: :inet.port_number()},
          database: %{
            adapter: :sqlite | :postgres | :mysql,
            path: Path.t(),
            url: Secret.t() | nil,
            pool_size: pos_integer(),
            ssl: boolean(),
            timeout: pos_integer()
          },
          log: %{level: Logger.level()}
        }

  @log_levels [:emergency, :alert, :critical, :error, :warning, :notice, :info, :debug]

  @schema [
    {:server,
     {:section,
      [
        # The URL users and clients reach the server at, without a trailing
        # "/". Realm issuers are built from it.
        {:public_url, {:url, ["http", "https"]}, default: "http://localhost:4000"},
        # Signs and encrypts cookies. At least 64 bytes; generate one with
        # `openssl rand -base64 64`.
        {:secret_key_base, :secret, required: true, min_length: 64}
      ]}, []},
    {:http,
     {:section,
      [
        {:ip, :ip_address, default: "127.0.0.1"},
        {:port, {:integer, 1, 65_535}, default: 4000}
      ]}, []},
    {:database,
     {:section,
      [
        {:adapter, {:enum, [:sqlite, :postgres, :mysql]}, default: "sqlite"},
        # SQLite only: the database file. A relative path is relative to
        # the config file's directory.
        {:path, :path, default: "/var/lib/authmk_oauth_provider/data.db"},
        # PostgreSQL and MySQL only: "postgres://user:password@host/database".
        {:url, :secret, []},
        {:pool_size, {:integer, 1, 1_000}, default: 10},
        # PostgreSQL and MySQL only: verify the server's certificate.
        {:ssl, :boolean, default: false},
        {:timeout, :duration, default: "15s"}
      ]}, []},
    {:log,
     {:section,
      [
        {:level, {:enum, @log_levels}, default: "info"}
      ]}, []}
  ]

  @doc """
  Returns the config file path: `$AUTHMK_OAUTH_PROVIDER_CONFIG` if set,
  otherwise the application's `:config_path`.
  """
  @spec path() :: Path.t()
  def path do
    System.get_env(@env_var) || Application.fetch_env!(:authmk_oauth_provider, :config_path)
  end

  @doc "Reads and validates the config file at `path`."
  @spec load(Path.t()) :: {:ok, t()} | {:error, [Error.t()]}
  def load(path) do
    case File.read(path) do
      {:ok, contents} ->
        parse(contents, Path.dirname(Path.expand(path)))

      {:error, reason} ->
        {:error, [%Error{reason: "cannot read #{path}: #{:file.format_error(reason)}"}]}
    end
  end

  @doc """
  Validates config file contents. Relative paths in it are expanded
  against `dir`, the config file's directory.
  """
  @spec parse(String.t(), Path.t()) :: {:ok, t()} | {:error, [Error.t()]}
  def parse(contents, dir \\ File.cwd!()) do
    with {:ok, decoded} <- decode(contents),
         {:ok, config} <- Schema.validate(decoded, @schema) do
      config
      |> update_in([:database, :path], &Path.expand(&1, dir))
      |> check()
    end
  end

  defp decode(contents) do
    case Toml.decode(contents) do
      {:ok, decoded} -> {:ok, decoded}
      {:error, {:invalid_toml, reason}} -> {:error, [%Error{reason: "invalid TOML: #{reason}"}]}
      {:error, reason} -> {:error, [%Error{reason: "invalid TOML: #{inspect(reason)}"}]}
    end
  end

  # Rules that span several keys.
  defp check(config) do
    errors = database_errors(config.database)
    if errors == [], do: {:ok, config}, else: {:error, errors}
  end

  defp database_errors(%{adapter: :sqlite}), do: []

  defp database_errors(%{adapter: adapter, url: url}) do
    driver = AuthmkOAuthProvider.Repo.driver(adapter)

    cond do
      AuthmkOAuthProvider.Repo.module(adapter) == nil ->
        [
          %Error{
            path: ["database", "adapter"],
            reason: "#{adapter} needs #{driver}, which this build does not include"
          }
        ]

      url == nil ->
        [%Error{path: ["database", "url"], reason: "is required for #{adapter}"}]

      true ->
        []
    end
  end

  @doc "Formats errors for the terminal, one per line."
  @spec format_errors([Error.t()]) :: String.t()
  def format_errors(errors), do: Enum.map_join(errors, "\n", &("  " <> Exception.message(&1)))

  @doc "Stores the running config."
  @spec put(t()) :: :ok
  def put(config), do: :persistent_term.put(__MODULE__, config)

  @doc "Returns the running config."
  @spec get() :: t()
  def get, do: :persistent_term.get(__MODULE__)
end
