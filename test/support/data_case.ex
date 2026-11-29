defmodule AuthmkOAuthProvider.DataCase do
  @moduledoc """
  The setup for tests that use the database.

  Each test gets its own database, migrated from empty: a SQLite file, or
  with `TEST_DATABASE=postgres` or `mysql`, a database on that server
  (`compose.yml`). The test process is pointed at it with
  `Repo.put_dynamic_repo/1`, so tests can run with `async: true`.
  """

  use ExUnit.CaseTemplate

  alias AuthmkOAuthProvider.Config.Secret

  using do
    quote do
      alias AuthmkOAuthProvider.Repo

      import Ecto
      import Ecto.Changeset
      import Ecto.Query
      import AuthmkOAuthProvider.DataCase
    end
  end

  setup tags do
    AuthmkOAuthProvider.DataCase.setup_database(tags)
  end

  @doc """
  Starts a migrated database for the test, on the adapter the test config
  names, and selects it for the test process. Returns `%{repo: pid}`.

  SQLite gets a new file; PostgreSQL and MySQL a new database on the
  configured server, dropped when the test ends.
  """
  def setup_database(_tags) do
    config = test_database(AuthmkOAuthProvider.Config.get().database)

    pid =
      start_supervised!(%{
        id: :repo,
        start: {AuthmkOAuthProvider.Repo, :start_unnamed, [config]},
        type: :supervisor
      })

    AuthmkOAuthProvider.Repo.put_dynamic_repo(pid)
    %{repo: pid}
  end

  defp test_database(%{adapter: :sqlite}) do
    dir = Path.join([File.cwd!(), "tmp", "test", "db-#{System.unique_integer([:positive])}"])
    File.rm_rf!(dir)
    on_exit(fn -> File.rm_rf(dir) end)
    %{adapter: :sqlite, path: Path.join(dir, "test.db"), pool_size: 1, timeout: 15_000}
  end

  defp test_database(%{adapter: adapter, url: url} = config) do
    name = "authmk_test_#{System.unique_integer([:positive])}"
    url = %{URI.parse(Secret.value(url)) | path: "/" <> name} |> URI.to_string()
    adapter_module = AuthmkOAuthProvider.Repo.module(adapter).__adapter__()
    options = Ecto.Repo.Supervisor.parse_url(url)

    :ok = adapter_module.storage_up(options)
    # Runs after the test's repo has stopped.
    on_exit(fn -> adapter_module.storage_down(options) end)

    # Migrations need two connections on these adapters.
    %{config | url: %Secret{value: url, source: :inline}, pool_size: 2}
  end

  @doc """
  A helper that transforms changeset errors into a map of messages.

      assert {:error, changeset} = Accounts.create_user(%{password: "short"})
      assert "password is too short" in errors_on(changeset).password
      assert %{password: ["password is too short"]} = errors_on(changeset)

  """
  def errors_on(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {message, opts} ->
      Regex.replace(~r"%{(\w+)}", message, fn _, key ->
        opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
      end)
    end)
  end
end
