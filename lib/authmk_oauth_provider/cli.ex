defmodule AuthmkOAuthProvider.CLI do
  @moduledoc """
  The `authmk_oauth_providerctl` command line.

  Releases ship `bin/authmk_oauth_providerctl`, which runs `main/1` with
  `bin/authmk_oauth_provider eval`: the application is not started, so
  the commands work whether or not the server is running.

      authmk_oauth_providerctl config check [PATH]
      authmk_oauth_providerctl config show [PATH]
      authmk_oauth_providerctl migrate
      authmk_oauth_providerctl admin create EMAIL [--username NAME] [--password-file PATH]
      authmk_oauth_providerctl realm create NAME [--display-name TEXT]
      authmk_oauth_providerctl realm list
      authmk_oauth_providerctl member add REALM EMAIL
      authmk_oauth_providerctl client create REALM CLIENT_ID [OPTIONS]
      authmk_oauth_providerctl client list REALM
      authmk_oauth_providerctl client rotate-secret REALM CLIENT_ID
      authmk_oauth_providerctl client delete REALM CLIENT_ID
      authmk_oauth_providerctl health
      authmk_oauth_providerctl version

  Commands read the config file given with `--config PATH`, or the
  default one (`AuthmkOAuthProvider.Config.path/0`).
  """

  alias Authmk.Plugins.Admin
  alias AuthmkOAuthProvider.{Auth, Clients, Config, Realms, Repo}
  alias AuthmkOAuthProvider.Realms.Members

  @version Mix.Project.config()[:version]

  @client_options [
    name: :string,
    public: :boolean,
    bearer_only: :boolean,
    redirect_uri: [:string, :keep],
    post_logout_redirect_uri: [:string, :keep],
    web_origin: [:string, :keep],
    service_accounts: :boolean,
    standard_flow: :boolean,
    consent: :boolean
  ]

  @usage """
  Usage: authmk_oauth_providerctl [--config PATH] COMMAND

  Commands:
    config check [PATH]   Validate the config file
    config show [PATH]    Print the config with every default filled in; secrets are redacted
    migrate               Create the database if needed and apply pending migrations
                          (the server also does this when it starts)
    admin create EMAIL    Create an admin of the master realm (or make an existing
                          user one). The password is read from --password-file PATH;
                          otherwise it is asked for (twice, without echo) in a
                          terminal, or read from the first line of standard input. Options:
                          --username NAME, --password-file PATH
    realm create NAME     Create a realm. Options: --display-name TEXT
    realm list            List the realms
    member add REALM EMAIL
                          Add an existing user to a realm
    client create REALM CLIENT_ID
                          Create an OAuth client and print its secret (shown once).
                          Options: --name TEXT, --public, --bearer-only,
                          --redirect-uri URI, --post-logout-redirect-uri URI,
                          --web-origin ORIGIN (each may repeat; "+" means the
                          redirect URIs' origins), --service-accounts,
                          --no-standard-flow, --consent
    client list REALM     List a realm's clients
    client rotate-secret REALM CLIENT_ID
                          Give a client a new secret (the old one stops working)
    client delete REALM CLIENT_ID
                          Delete a client, with its tokens and consents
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

  defp command(["admin", "create", email | options], path) do
    case OptionParser.parse(options, strict: [username: :string, password_file: :string]) do
      {opts, [], []} -> with_config(path, &admin_create(&1, email, opts))
      _invalid -> command(["admin", "create"], path)
    end
  end

  defp command(["realm", "create", name | options], path) do
    case OptionParser.parse(options, strict: [display_name: :string]) do
      {opts, [], []} -> with_auth(path, fn -> realm_create(name, opts) end)
      _invalid -> usage_error(["realm", "create" | options])
    end
  end

  defp command(["realm", "list"], path), do: with_auth(path, &realm_list/0)

  defp command(["member", "add", realm, email], path),
    do: with_auth(path, fn -> with_realm(realm, &member_add(&1, email)) end)

  defp command(["client", "create", realm, client_id | options], path) do
    case OptionParser.parse(options, strict: @client_options) do
      {opts, [], []} ->
        with_auth(path, fn -> with_realm(realm, &client_create(&1, client_id, opts)) end)

      _invalid ->
        usage_error(["client", "create", realm, client_id | options])
    end
  end

  defp command(["client", "list", realm], path),
    do: with_auth(path, fn -> with_realm(realm, &client_list/1) end)

  defp command(["client", "rotate-secret", realm, client_id], path) do
    with_auth(path, fn ->
      with_realm(realm, &with_client(&1, client_id, fn client -> client_rotate(client) end))
    end)
  end

  defp command(["client", "delete", realm, client_id], path) do
    with_auth(path, fn ->
      with_realm(realm, &with_client(&1, client_id, fn client -> client_delete(client) end))
    end)
  end

  defp command(["version"], _path), do: info("authmk_oauth_provider #{@version}")

  defp command(help, _path) when help in [[], ["help"], ["--help"], ["-h"]],
    do: info(String.trim_trailing(@usage))

  defp command(argv, _path), do: usage_error(argv)

  defp usage_error(argv) do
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

  # Starts the database and authmk without the server (or uses the
  # running ones, in tests), as `migrate` does.
  defp admin_create(config, email, opts) do
    with {:ok, password} <- read_password(opts[:password_file]),
         :ok <- start_auth(config),
         {:ok, master} <- Realms.ensure_master(),
         {:ok, user, status} <- Admin.create_admin(Auth, email: email, password: password),
         :ok <- set_username(user, opts[:username]),
         :ok <- join(master, user) do
      info("#{email}: admin of the master realm (#{status})")
    else
      {:error, %Authmk.Error{message: message}} -> fail("admin create failed: #{message}")
      {:error, message} when is_binary(message) -> fail("admin create failed: #{message}")
      {:error, reason} -> fail("admin create failed: #{format_reason(reason)}")
    end
  end

  # Realms and clients, with the database and authmk started, and the
  # master realm made, as at startup.
  defp with_auth(path, fun) do
    with_config(path, fn config ->
      with :ok <- start_auth(config),
           {:ok, _master} <- Realms.ensure_master() do
        fun.()
      else
        {:error, reason} -> fail("cannot start: #{format_reason(reason)}")
      end
    end)
  end

  defp with_realm(name, fun) do
    case Realms.get_by_name(name) do
      nil -> fail("no realm named #{name}")
      realm -> fun.(realm)
    end
  end

  defp with_client(realm, client_id, fun) do
    case Clients.get(realm, client_id) do
      nil -> fail("no client #{client_id} in realm #{realm.name}")
      client -> fun.(client)
    end
  end

  defp realm_create(name, opts) do
    case Realms.create(%{name: name, display_name: opts[:display_name]}) do
      {:ok, realm} -> info("realm #{realm.name} created")
      {:error, changeset} -> fail("realm create failed: " <> changeset_errors(changeset))
    end
  end

  defp realm_list do
    for realm <- Realms.list() do
      state = if realm.enabled, do: "enabled", else: "disabled"
      IO.puts("#{realm.name}\t#{state}\t#{realm.display_name}")
    end

    0
  end

  defp member_add(realm, email) do
    with %{} = user <-
           Authmk.Store.get_by(Realms.ctx(), :user, email: Authmk.Email.normalize(email)),
         {:ok, _member} <- Members.add(realm, user.id) do
      info("#{email}: member of #{realm.name}")
    else
      nil -> fail("no user with the email #{email}")
      {:error, reason} -> fail("member add failed: #{format_reason(reason)}")
    end
  end

  defp client_create(realm, client_id, opts) do
    kind =
      cond do
        opts[:public] -> "public"
        opts[:bearer_only] -> "bearer_only"
        true -> "confidential"
      end

    attrs = %{
      client_id: client_id,
      name: opts[:name],
      kind: kind,
      redirect_uris: Keyword.get_values(opts, :redirect_uri),
      post_logout_redirect_uris: Keyword.get_values(opts, :post_logout_redirect_uri),
      web_origins: Keyword.get_values(opts, :web_origin),
      service_accounts: opts[:service_accounts] == true,
      standard_flow: opts[:standard_flow] != false and kind != "bearer_only",
      consent_required: opts[:consent] == true
    }

    case Clients.create(realm, attrs) do
      {:ok, client} ->
        IO.puts("client #{client.client_id} created in realm #{realm.name}")
        if client.secret, do: IO.puts("secret: #{client.secret}")
        0

      {:error, changeset} ->
        fail("client create failed: " <> changeset_errors(changeset))
    end
  end

  defp client_list(realm) do
    for client <- Clients.list(realm) do
      state = if client.enabled, do: "enabled", else: "disabled"
      IO.puts("#{client.client_id}\t#{client.kind}\t#{state}\t#{client.name}")
    end

    0
  end

  defp client_rotate(client) do
    case Clients.rotate_secret(client) do
      {:ok, rotated} -> info("secret: #{rotated.secret}")
      {:error, :no_secret} -> fail("#{client.client_id} has no secret (a public client)")
    end
  end

  defp client_delete(client) do
    :ok = Clients.delete(client)
    info("client #{client.client_id} deleted")
  end

  defp changeset_errors(changeset) do
    changeset
    |> Ecto.Changeset.traverse_errors(fn {message, opts} ->
      Enum.reduce(opts, message, fn {key, value}, acc ->
        String.replace(acc, "%{#{key}}", to_string(value))
      end)
    end)
    |> Enum.map_join("; ", fn {field, messages} -> "#{field} #{Enum.join(messages, ", ")}" end)
  end

  defp read_password(nil) do
    if Keyword.get(:io.getopts(), :stdin, false), do: ask_password(), else: read_line()
  end

  defp read_password(path) do
    case File.read(path) do
      {:ok, contents} -> {:ok, String.trim_trailing(contents, "\n")}
      {:error, reason} -> {:error, "cannot read #{path}: #{:file.format_error(reason)}"}
    end
  end

  defp read_line do
    case IO.gets("") do
      line when is_binary(line) -> {:ok, String.trim_trailing(line, "\n")}
      _eof -> {:error, "no password on standard input"}
    end
  end

  # In a terminal: asked twice, not shown. Prompts go to standard error.
  defp ask_password do
    with {:ok, tty} <- terminal(),
         {:ok, password} <- hidden(tty, "Password: "),
         {:ok, ^password} <- hidden(tty, "Repeat password: ") do
      {:ok, password}
    else
      {:ok, _other} -> {:error, "the passwords don't match"}
      error -> error
    end
  end

  defp hidden(tty, prompt) do
    with :ok <- stty(tty, "-echo") do
      IO.write(:stderr, prompt)

      try do
        read_line()
      after
        _ = stty(tty, "echo")
        IO.write(:stderr, "\n")
      end
    end
  end

  # Erlang can't turn off echo without its own shell, and the commands it
  # runs have no controlling terminal (no /dev/tty): stty is pointed at
  # the device behind standard input instead.
  defp terminal do
    with {:error, _reason} <- File.read_link("/proc/self/fd/0"),
         {name, 0} <- System.cmd("ps", ["-o", "tty=", "-p", System.pid()]),
         "/dev/" <> _rest = tty <- "/dev/" <> String.trim(name),
         true <- File.exists?(tty) do
      {:ok, tty}
    else
      {:ok, "/dev/" <> _rest} = found -> found
      _other -> {:error, "cannot hide the password here; use --password-file or standard input"}
    end
  end

  defp stty(tty, mode) do
    case System.cmd("sh", ["-c", ~S(stty "$1" < "$2"), "sh", mode, tty], stderr_to_stdout: true) do
      {_output, 0} ->
        :ok

      {_output, _status} ->
        {:error, "cannot hide the password here; use --password-file or standard input"}
    end
  end

  defp start_auth(%{database: database} = config) do
    {:ok, _apps} =
      Application.ensure_all_started([:ssl, :ecto_sql, :authmk, Repo.driver(database.adapter)])

    with {:ok, pid} <- Repo.start_unnamed(database) do
      Repo.use_adapter(database.adapter)
      Repo.put_dynamic_repo(pid)
      # The command exits when it is done: background jobs (emails,
      # clean-ups) run in this process, so they finish first and use
      # its repo.
      Auth.configure(config, background: :inline)
      start_auth_supervisor(Process.whereis(Module.concat(Auth, Supervisor)))
    end
  end

  defp start_auth_supervisor(nil) do
    with {:ok, _pid} <- Supervisor.start_link([Auth], strategy: :one_for_one), do: :ok
  end

  # Already running: the server's own, in tests.
  defp start_auth_supervisor(_pid), do: :ok

  defp set_username(_user, nil), do: :ok

  defp set_username(user, username) do
    with {:ok, _user} <- Authmk.Store.update(Realms.ctx(), :user, user, %{username: username}),
         do: :ok
  end

  defp join(master, user) do
    case Members.get(master, user.id) do
      nil -> with {:ok, _member} <- Members.add(master, user.id, "owner"), do: :ok
      _member -> :ok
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
