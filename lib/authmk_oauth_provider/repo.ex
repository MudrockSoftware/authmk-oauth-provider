defmodule AuthmkOAuthProvider.Repo do
  @moduledoc """
  The database, through Ecto.

  The adapter comes from the `[database]` config section: SQLite (the
  default, a single file), PostgreSQL, or MySQL. Ecto fixes a repo's
  adapter at compile time, so each adapter has its own repo module
  (`AuthmkOAuthProvider.Repo.SQLite`, `.Postgres`, `.MySQL`); this module
  starts the one the config asks for and forwards the usual repo functions
  (`all/2`, `insert/2`, `transaction/2`, ...) to it.

  The database is migrated at startup, before anything else uses it, so a
  new version updates the schema by itself. Migrations are compiled
  modules in `lib/authmk_oauth_provider/repo/migrations/`, one per table,
  listed in `migrations/0`. They must work on all three adapters.

  Tests start one repo per test on its own SQLite file and select it for
  the test process with `put_dynamic_repo/1`.
  """

  alias AuthmkOAuthProvider.Config.Secret

  @type adapter :: :sqlite | :postgres | :mysql

  # {version, module}, in order. Never edit or remove a migration that has
  # shipped; change the schema with a new one.
  @migrations [
    {20_261_129_000_001, AuthmkOAuthProvider.Repo.Migrations.CreateAuthmkTables},
    {20_261_129_000_002, AuthmkOAuthProvider.Repo.Migrations.CreateRealms},
    {20_261_129_000_003, AuthmkOAuthProvider.Repo.Migrations.CreateRealmPasswordPolicies},
    {20_261_129_000_004, AuthmkOAuthProvider.Repo.Migrations.CreateRealmBruteForcePolicies},
    {20_261_129_000_005, AuthmkOAuthProvider.Repo.Migrations.CreateRealmSessions},
    {20_261_129_000_006, AuthmkOAuthProvider.Repo.Migrations.CreateRealmLoginFailures},
    {20_261_129_000_007, AuthmkOAuthProvider.Repo.Migrations.CreatePasswordHistory},
    {20_261_129_000_008, AuthmkOAuthProvider.Repo.Migrations.CreateRealmEmailSettings},
    {20_261_129_000_009, AuthmkOAuthProvider.Repo.Migrations.CreateRealmUserAttributes},
    {20_261_129_000_010, AuthmkOAuthProvider.Repo.Migrations.CreateRealmUserAttributeOptions},
    {20_261_129_000_011, AuthmkOAuthProvider.Repo.Migrations.CreateRealmUserAttributeValues},
    {20_261_208_000_001, AuthmkOAuthProvider.Repo.Migrations.CreateRealmOAuthSettings},
    {20_261_208_000_002, AuthmkOAuthProvider.Repo.Migrations.CreateRealmClientSettings},
    {20_261_208_000_003, AuthmkOAuthProvider.Repo.Migrations.CreateRealmLoginSettings},
    {20_261_208_000_004, AuthmkOAuthProvider.Repo.Migrations.CreateRealmLocalizationSettings},
    {20_261_208_000_005, AuthmkOAuthProvider.Repo.Migrations.CreateRealmBranding},
    {20_261_208_000_006, AuthmkOAuthProvider.Repo.Migrations.AddAuthmkTwoFactor},
    {20_261_220_000_001, AuthmkOAuthProvider.Repo.Migrations.AddRealmSignInOptions},
    {20_261_220_000_002, AuthmkOAuthProvider.Repo.Migrations.AddAuthmkPasskeys},
    {20_261_220_000_003, AuthmkOAuthProvider.Repo.Migrations.CreateKnownBrowsers},
    {20_261_229_000_001, AuthmkOAuthProvider.Repo.Migrations.CreateRoles},
    {20_261_229_000_002, AuthmkOAuthProvider.Repo.Migrations.CreateRoleComposites},
    {20_261_229_000_003, AuthmkOAuthProvider.Repo.Migrations.CreateGroups},
    {20_261_229_000_004, AuthmkOAuthProvider.Repo.Migrations.CreateGroupMembers},
    {20_261_229_000_005, AuthmkOAuthProvider.Repo.Migrations.CreateUserRoles},
    {20_261_229_000_006, AuthmkOAuthProvider.Repo.Migrations.CreateGroupRoles},
    {20_261_229_000_007, AuthmkOAuthProvider.Repo.Migrations.AddAuthmkAuditEvents},
    {20_261_229_000_008, AuthmkOAuthProvider.Repo.Migrations.CreateClaimMappers}
  ]

  @doc "The migrations, in order, as `{version, module}`."
  @spec migrations() :: [{pos_integer(), module()}]
  def migrations, do: @migrations

  @doc "Returns the repo module for `adapter`, or `nil` if its driver is missing."
  @spec module(adapter()) :: module() | nil
  def module(:sqlite), do: AuthmkOAuthProvider.Repo.SQLite
  def module(:postgres), do: loaded(AuthmkOAuthProvider.Repo.Postgres)
  def module(:mysql), do: loaded(AuthmkOAuthProvider.Repo.MySQL)

  defp loaded(module), do: if(Code.ensure_loaded?(module), do: module)

  @doc "The driver an adapter needs, for error messages."
  @spec driver(adapter()) :: atom()
  def driver(:sqlite), do: :ecto_sqlite3
  def driver(:postgres), do: :postgrex
  def driver(:mysql), do: :myxql

  @doc "The running repo module."
  @spec current() :: module()
  def current, do: :persistent_term.get(__MODULE__, AuthmkOAuthProvider.Repo.SQLite)

  @doc """
  Makes `adapter`'s repo module the one this module forwards to, for tools
  that start a repo with `start_unnamed/1` without the server.
  """
  @spec use_adapter(adapter()) :: :ok
  def use_adapter(adapter), do: :persistent_term.put(__MODULE__, module(adapter))

  @doc false
  def child_spec(config) do
    %{id: __MODULE__, start: {__MODULE__, :start_link, [config]}, type: :supervisor}
  end

  @doc """
  Starts the repo for `config` (the `[database]` section) and migrates the
  database. The repo is registered under its module name and becomes the
  one this module forwards to.
  """
  @spec start_link(map()) :: {:ok, pid()} | {:error, term()}
  def start_link(config) do
    module = module(config.adapter)

    with {:ok, pid} <- start_repo(config, module, module) do
      :persistent_term.put(__MODULE__, module)
      {:ok, pid}
    end
  end

  @doc """
  Starts an unnamed repo for `config` and migrates it; for tests and
  tools that need a database of their own. Select it in a process with
  `put_dynamic_repo/1`.
  """
  @spec start_unnamed(map()) :: {:ok, pid()} | {:error, term()}
  def start_unnamed(config), do: start_repo(config, module(config.adapter), nil)

  defp start_repo(config, module, name) do
    with :ok <- prepare(config),
         # Query logs would carry personal data and token hashes. One
         # telemetry prefix for every adapter.
         {:ok, pid} <-
           module.start_link(
             [name: name, log: false, telemetry_prefix: [:authmk_oauth_provider, :repo]] ++
               options(config)
           ) do
      case migrate(module, name || pid) do
        :ok ->
          {:ok, pid}

        {:error, reason} ->
          Supervisor.stop(pid)
          {:error, {:migration_failed, reason}}
      end
    end
  end

  @doc "Runs the pending migrations on the repo `module` registered as `name` (or a pid)."
  @spec migrate(module(), GenServer.server()) :: :ok | {:error, String.t()}
  def migrate(module, name) do
    Ecto.Migrator.run(module, @migrations, :up,
      all: true,
      dynamic_repo: name,
      log: false,
      log_migrations_sql: false,
      log_migrator_sql: false
    )

    :ok
  rescue
    error -> {:error, Exception.message(error)}
  end

  @doc "Selects the repo (a name or pid) the calling process uses."
  @spec put_dynamic_repo(GenServer.server()) :: GenServer.server()
  def put_dynamic_repo(repo), do: current().put_dynamic_repo(repo)

  @doc """
  Tests only (`config :authmk_oauth_provider, inherit_dynamic_repo: true`):
  selects the repo of the process that started this one (`$callers`), for
  processes tests start indirectly, like LiveViews. Does nothing otherwise.
  """
  @spec inherit_dynamic_repo() :: :ok
  def inherit_dynamic_repo do
    with true <- Application.get_env(:authmk_oauth_provider, :inherit_dynamic_repo, false),
         repo when not is_nil(repo) <-
           Enum.find_value(Process.get(:"$callers", []), &callers_repo/1) do
      _previous = put_dynamic_repo(repo)
    end

    :ok
  end

  defp callers_repo(caller) do
    key = {current(), :dynamic_repo}

    with {:dictionary, dictionary} <- Process.info(caller, :dictionary),
         {^key, repo} <- List.keyfind(dictionary, key, 0),
         do: repo,
         else: (_none -> nil)
  end

  # The repo functions application code uses, forwarded to the running
  # repo module.
  @forwarded [
    all: [1, 2],
    one: [1, 2],
    one!: [1, 2],
    get: [2, 3],
    get!: [2, 3],
    get_by: [2, 3],
    get_by!: [2, 3],
    exists?: [1, 2],
    aggregate: [2, 3, 4],
    insert: [1, 2],
    insert!: [1, 2],
    insert_or_update: [1, 2],
    update: [1, 2],
    update!: [1, 2],
    delete: [1, 2],
    delete!: [1, 2],
    insert_all: [2, 3],
    update_all: [2, 3],
    delete_all: [1, 2],
    preload: [2, 3],
    reload: [1, 2],
    transaction: [1, 2],
    transact: [1, 2],
    rollback: [1],
    in_transaction?: [0],
    checkout: [1, 2],
    query: [1, 2, 3],
    query!: [1, 2, 3],
    stream: [1, 2],
    __adapter__: [0]
  ]

  for {function, arities} <- @forwarded, arity <- arities do
    args = Macro.generate_arguments(arity, __MODULE__)
    @doc false
    def unquote(function)(unquote_splicing(args)),
      do: current().unquote(function)(unquote_splicing(args))
  end

  # SQLite needs its directory and WAL mode; the others need nothing.
  defp prepare(%{adapter: :sqlite, path: path}) do
    case File.mkdir_p(Path.dirname(path)) do
      :ok -> init_sqlite(path)
      {:error, reason} -> {:error, {:database_directory, reason}}
    end
  end

  defp prepare(_config), do: :ok

  # Switching a database to WAL needs an exclusive lock. With several pool
  # connections doing it at once on a new file, all but one fail with
  # "database is locked", so do it once, alone, first.
  defp init_sqlite(path) do
    with {:ok, db} <- Exqlite.Sqlite3.open(path) do
      result = Exqlite.Sqlite3.execute(db, "PRAGMA journal_mode = WAL")
      Exqlite.Sqlite3.close(db)
      # The database holds password hashes and keys: owner only.
      File.chmod(path, 0o600)
      result
    end
  end

  defp options(%{adapter: :sqlite} = config) do
    [
      database: config.path,
      pool_size: config.pool_size,
      timeout: config.timeout,
      journal_mode: :wal,
      busy_timeout: 5_000
    ]
  end

  defp options(config) do
    [
      url: Secret.value(config.url),
      pool_size: config.pool_size,
      timeout: config.timeout
    ] ++ ssl(config)
  end

  defp ssl(%{ssl: true, url: url}) do
    host = URI.parse(Secret.value(url)).host

    [
      ssl: [
        verify: :verify_peer,
        cacerts: :public_key.cacerts_get(),
        server_name_indication: String.to_charlist(host),
        customize_hostname_check: [match_fun: :public_key.pkix_verify_hostname_match_fun(:https)]
      ]
    ]
  end

  defp ssl(_config), do: []
end
