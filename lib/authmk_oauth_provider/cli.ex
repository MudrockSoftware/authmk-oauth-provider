defmodule AuthmkOAuthProvider.CLI do
  @moduledoc """
  The `authmk_oauth_providerctl` command line.

  Releases ship `bin/authmk_oauth_providerctl`, which runs `main/1` with
  `bin/authmk_oauth_provider eval`: the application is not started, so
  the commands work whether or not the server is running.

      authmk_oauth_providerctl config check [PATH]
      authmk_oauth_providerctl config show [PATH]
      authmk_oauth_providerctl migrate
      authmk_oauth_providerctl health
      authmk_oauth_providerctl version

  Commands read the config file given with `--config PATH`, or the
  default one (`AuthmkOAuthProvider.Config.path/0`).
  """

  alias AuthmkOAuthProvider.{Config, Repo}

  @version Mix.Project.config()[:version]

  @usage """
  Usage: authmk_oauth_providerctl [--config PATH] COMMAND

  Commands:
    config check [PATH]   Validate the config file
    config show [PATH]    Print the config with every default filled in; secrets are redacted
    migrate               Create the database if needed and apply pending migrations
                          (the server also does this when it starts)
    health                Ask the running server's management listener whether it is ready
    version               Print the version
    help                  Show this help

  The config file is --config PATH, $AUTHMK_OAUTH_PROVIDER_CONFIG, or
  /etc/authmk_oauth_provider/config.toml.
  """

  @doc "Runs the command in `argv` and halts the VM with its exit status."
  @spec main([String.t()]) :: no_return()
  def main(argv), do: argv |> run() |> System.halt()

  @doc "Runs the command in `argv` and returns its exit status."
  @spec run([String.t()]) :: non_neg_integer()
  def run(["--config", path | rest]), do: command(rest, path)
  def run(argv), do: command(argv, nil)

  defp command(["config", "check"], path), do: config_check(path || Config.path())
  defp command(["config", "check", path], _path), do: config_check(path)
  defp command(["config", "show"], path), do: config_show(path || Config.path())
  defp command(["config", "show", path], _path), do: config_show(path)
  defp command(["migrate"], path), do: with_config(path, &migrate/1)
  defp command(["health"], path), do: with_config(path, &health/1)
  defp command(["version"], _path), do: info("authmk_oauth_provider #{@version}")

  defp command(help, _path) when help in [[], ["help"], ["--help"], ["-h"]],
    do: info(String.trim_trailing(@usage))

  defp command(argv, _path) do
    IO.puts(:stderr, "unknown command: #{Enum.join(argv, " ")}\n\n" <> @usage)
    2
  end

  defp config_check(path) do
    case Config.load(path) do
      {:ok, _config} -> info("#{path}: OK")
      {:error, errors} -> fail("#{path}: invalid\n" <> Config.format_errors(errors))
    end
  end

  defp config_show(path) do
    with_config(path, fn config ->
      IO.write(Config.dump(config))
      0
    end)
  end

  defp with_config(path, fun) do
    path = path || Config.path()

    case Config.load(path) do
      {:ok, config} -> fun.(config)
      {:error, errors} -> fail("#{path}: invalid\n" <> Config.format_errors(errors))
    end
  end

  # Starting the repo migrates it (Repo.start_unnamed/1).
  defp migrate(%{database: database}) do
    {:ok, _apps} =
      Application.ensure_all_started([:ssl, :ecto_sql, Repo.driver(database.adapter)])

    case Repo.start_unnamed(database) do
      {:ok, pid} ->
        Supervisor.stop(pid)
        info("database migrated (#{length(Repo.migrations())} migrations)")

      {:error, reason} ->
        fail("migration failed: #{format_reason(reason)}")
    end
  end

  defp health(%{management: %{enabled: false}}),
    do: fail("the management listener is off ([management] enabled = false)")

  defp health(%{management: %{ip: ip, port: port}}) do
    {:ok, _apps} = Application.ensure_all_started(:req)
    host = ip |> wildcard_to_loopback() |> :inet.ntoa() |> List.to_string()
    host = if String.contains?(host, ":"), do: "[#{host}]", else: host
    url = "http://#{host}:#{port}/health/ready"

    case Req.get(url, retry: false, redirect: false, receive_timeout: 5_000) do
      {:ok, %Req.Response{status: 200}} ->
        info("ready")

      {:ok, %Req.Response{status: status, body: body}} ->
        fail("not ready (#{status}): #{inspect(body)}")

      {:error, exception} ->
        fail("cannot reach #{url}: #{Exception.message(exception)}")
    end
  end

  defp wildcard_to_loopback({0, 0, 0, 0}), do: {127, 0, 0, 1}
  defp wildcard_to_loopback({0, 0, 0, 0, 0, 0, 0, 0}), do: {0, 0, 0, 0, 0, 0, 0, 1}
  defp wildcard_to_loopback(ip), do: ip

  defp format_reason({:migration_failed, message}), do: message
  defp format_reason(%{__exception__: true} = exception), do: Exception.message(exception)
  defp format_reason(reason), do: inspect(reason)

  defp info(message) do
    IO.puts(message)
    0
  end

  defp fail(message) do
    IO.puts(:stderr, message)
    1
  end
end
