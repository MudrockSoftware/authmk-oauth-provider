defmodule AuthmkOAuthProvider.Repo.Migrations.CreateRealmSessions do
  @moduledoc false
  use Ecto.Migration

  def change do
    create table(:realm_sessions, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :realm_id, references(:realms, type: :binary_id, on_delete: :delete_all), null: false

      add :session_id, references(:sessions, type: :binary_id, on_delete: :delete_all),
        null: false

      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :remember_me, :boolean, null: false
      add :authenticated_at, :utc_datetime, null: false
      add :last_seen_at, :utc_datetime, null: false
    end

    create unique_index(:realm_sessions, [:session_id, :realm_id])
    create index(:realm_sessions, [:realm_id, :user_id])
  end
end
