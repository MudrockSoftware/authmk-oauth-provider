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
          http: %{enabled: boolean(), ip: :inet.ip_address(), port: :inet.port_number()},
          https: %{
            enabled: boolean(),
            ip: :inet.ip_address(),
            port: :inet.port_number(),
            certificate_file: Path.t() | nil,
            key_file: Path.t() | nil,
            reload_interval: pos_integer()
          },
          proxy: %{trusted: [AuthmkOAuthProvider.CIDR.t()]},
          management: %{enabled: boolean(), ip: :inet.ip_address(), port: :inet.port_number()},
          database: %{
            adapter: :sqlite | :postgres | :mysql,
            path: Path.t(),
            url: Secret.t() | nil,
            pool_size: pos_integer(),
            ssl: boolean(),
            timeout: pos_integer()
          },
          log: %{level: Logger.level(), format: :text | :json}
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
        {:enabled, :boolean, default: true},
        {:ip, :ip_address, default: "127.0.0.1"},
        {:port, {:integer, 1, 65_535}, default: 4000}
      ]}, []},
    {:https,
     {:section,
      [
        {:enabled, :boolean, default: false},
        {:ip, :ip_address, default: "127.0.0.1"},
        {:port, {:integer, 1, 65_535}, default: 4443},
        # PEM files: the certificate followed by its intermediates, and the
        # unencrypted private key. Required when enabled.
        {:certificate_file, :absolute_path, []},
        {:key_file, :absolute_path, []},
        # How often to look for renewed certificate files.
        {:reload_interval, :duration, default: "1m"}
      ]}, []},
    {:proxy,
     {:section,
      [
        # Reverse proxies whose X-Forwarded-For, -Proto, -Host, and -Port
        # headers are believed. Requests from anywhere else keep their own
        # address and scheme, and those headers are removed.
        {:trusted, {:list, :cidr}, default: []}
      ]}, []},
    {:management,
     {:section,
      [
        # /health/live, /health/ready, and /metrics (Prometheus), on a
        # listener of their own. They need no authentication: keep this on
        # a private address.
        {:enabled, :boolean, default: true},
        {:ip, :ip_address, default: "127.0.0.1"},
        {:port, {:integer, 1, 65_535}, default: 9000}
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
        {:level, {:enum, @log_levels}, default: "info"},
        {:format, {:enum, [:text, :json]}, default: "text"}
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
    errors =
      listener_errors(config) ++ https_errors(config.https) ++ database_errors(config.database)

    if errors == [], do: {:ok, config}, else: {:error, errors}
  end

  defp listener_errors(config) do
    listeners =
      for section <- [:http, :https, :management],
          listener = config[section],
          listener.enabled,
          do: {section, listener}

    none =
      if Enum.any?(listeners, &(elem(&1, 0) in [:http, :https])),
        do: [],
        else: [%Error{path: ["http", "enabled"], reason: "http or https must be enabled"}]

    clashes =
      for {{a, first}, i} <- Enum.with_index(listeners),
          {{b, second}, j} <- Enum.with_index(listeners),
          i < j,
          first.port == second.port and overlap?(first.ip, second.ip) do
        %Error{
          path: [Atom.to_string(b), "port"],
          reason: "#{second.port} is already used by [#{a}]"
        }
      end

    none ++ clashes
  end

  # Two listeners on one port clash unless both have distinct specific
  # addresses of the same family.
  defp overlap?(a, b),
    do: a == b or wildcard?(a) or wildcard?(b) or tuple_size(a) != tuple_size(b)

  defp wildcard?(ip), do: ip in [{0, 0, 0, 0}, {0, 0, 0, 0, 0, 0, 0, 0}]

  defp https_errors(%{enabled: false}), do: []

  defp https_errors(%{certificate_file: cert, key_file: key}) when cert == nil or key == nil do
    for {name, nil} <- [certificate_file: cert, key_file: key] do
      %Error{path: ["https", Atom.to_string(name)], reason: "is required when https is enabled"}
    end
  end

  defp https_errors(%{certificate_file: cert, key_file: key}) do
    case AuthmkOAuthProvider.TLS.check(cert, key) do
      :ok -> []
      {:error, reason} -> [%Error{path: ["https"], reason: reason}]
    end
  end

  defp database_errors(%{adapter: :sqlite}), do: []

  defp database_errors(%{adapter: adapter, url: url, pool_size: pool_size}) do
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

      # Ecto's migrator holds a lock on one connection and migrates on another.
      pool_size < 2 ->
        [%Error{path: ["database", "pool_size"], reason: "must be at least 2 for #{adapter}"}]

      true ->
        []
    end
  end

  @doc """
  Formats `config` as TOML, with every default filled in. Secrets are
  shown by where they come from: the file or variable name, or
  `"<redacted>"` for inline values.
  """
  @spec dump(t()) :: String.t()
  def dump(config) do
    Enum.map_join(@schema, "\n", fn {section, {:section, fields}, _opts} ->
      values = Map.fetch!(config, section)

      lines =
        for {key, type, _opts} <- fields, value = Map.fetch!(values, key), value != nil do
          dump_field(key, type, value)
        end

      Enum.join(["[#{section}]" | lines], "\n") <> "\n"
    end)
  end

  defp dump_field(key, :secret, %Secret{source: source}) do
    case source do
      :inline -> ~s(#{key} = "<redacted>")
      {:file, path} -> "#{key}_file = #{toml_string(path)}"
      {:env, name} -> "#{key}_env = #{toml_string(name)}"
    end
  end

  defp dump_field(key, type, value), do: "#{key} = #{dump_value(type, value)}"

  defp dump_value(:duration, ms), do: toml_string(duration(ms))
  defp dump_value(:ip_address, ip), do: ip |> :inet.ntoa() |> List.to_string() |> toml_string()
  defp dump_value(:cidr, cidr), do: toml_string(AuthmkOAuthProvider.CIDR.to_string(cidr))
  defp dump_value(:boolean, value), do: to_string(value)
  defp dump_value({:integer, _min, _max}, value), do: Integer.to_string(value)
  defp dump_value({:enum, _values}, value), do: toml_string(Atom.to_string(value))

  defp dump_value({:list, type}, values),
    do: "[" <> Enum.map_join(values, ", ", &dump_value(type, &1)) <> "]"

  defp dump_value(_type, value) when is_binary(value), do: toml_string(value)

  defp duration(ms) do
    Enum.find_value([d: 86_400_000, h: 3_600_000, m: 60_000, s: 1_000], "#{ms}ms", fn {unit, size} ->
      if rem(ms, size) == 0, do: "#{div(ms, size)}#{unit}"
    end)
  end

  # TOML basic strings use JSON's escapes.
  defp toml_string(value), do: JSON.encode!(value)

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
