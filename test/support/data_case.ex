defmodule AuthmkOAuthProvider.DataCase do
  @moduledoc """
  The setup for tests that use the database.

  Each test gets its own SQLite database file, migrated from empty, and
  the test process is pointed at it with `Repo.put_dynamic_repo/1`. Tests
  can therefore run with `async: true`.
  """

  use ExUnit.CaseTemplate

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
  Starts a migrated SQLite database for the test and selects it for the
  test process. Returns `%{repo: pid}`.
  """
  def setup_database(_tags) do
    dir = Path.join([File.cwd!(), "tmp", "test", "db-#{System.unique_integer([:positive])}"])
    File.rm_rf!(dir)

    config = %{
      adapter: :sqlite,
      path: Path.join(dir, "test.db"),
      pool_size: 1,
      timeout: 15_000
    }

    pid =
      start_supervised!(%{
        id: :repo,
        start: {AuthmkOAuthProvider.Repo, :start_unnamed, [config]},
        type: :supervisor
      })

    AuthmkOAuthProvider.Repo.put_dynamic_repo(pid)
    on_exit(fn -> File.rm_rf(dir) end)
    %{repo: pid}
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
