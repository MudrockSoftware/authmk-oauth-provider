defmodule AuthmkOAuthProvider.Repo.Migrations.CreateRealmLoginFailures do
  @moduledoc false
  use Ecto.Migration

  def change do
    create table(:realm_login_failures, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :realm_id, references(:realms, type: :binary_id, on_delete: :delete_all), null: false
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :failures, :integer, null: false
      add :temporary_lockouts, :integer, null: false
      add :last_failure_at, :utc_datetime
      add :locked_until, :utc_datetime
      add :permanently_locked, :boolean, null: false
    end

    create unique_index(:realm_login_failures, [:realm_id, :user_id])
  end
end
