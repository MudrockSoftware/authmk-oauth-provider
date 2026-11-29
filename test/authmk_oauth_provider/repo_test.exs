defmodule AuthmkOAuthProvider.RepoTest do
  use AuthmkOAuthProvider.DataCase, async: true

  test "migrates the database at start", %{repo: repo} do
    versions =
      Ecto.Migrator.migrated_versions(Repo.current(), dynamic_repo: repo, log: false)

    assert versions == Enum.map(Repo.migrations(), &elem(&1, 0))
  end

  # A plugin or schema change in AuthmkOAuthProvider.Auth needs a new
  # migration; this fails until it has one.
  test "the migrations give authmk every table and column it uses" do
    assert Authmk.SchemaCheck.run(AuthmkOAuthProvider.Auth.config()) == :ok
  end

  test "forwards queries to the selected repo" do
    assert %{rows: [[1]]} = Repo.current().query!("SELECT 1")
    assert Repo.transaction(fn -> :done end) == {:ok, :done}
  end

  @tag :tmp_dir
  test "creates the SQLite file readable by its owner only", %{tmp_dir: dir} do
    path = Path.join([dir, "nested", "app.db"])
    config = %{adapter: :sqlite, path: path, pool_size: 1, timeout: 5_000}

    pid =
      start_supervised!(%{id: :own, start: {Repo, :start_unnamed, [config]}, type: :supervisor})

    assert is_pid(pid)
    assert File.stat!(path).mode |> Bitwise.band(0o777) == 0o600
  end

  test "knows which adapters this build includes" do
    assert Repo.module(:sqlite) == Repo.SQLite
    assert Repo.module(:postgres) == Repo.Postgres
    assert Repo.module(:mysql) == Repo.MySQL
  end
end
