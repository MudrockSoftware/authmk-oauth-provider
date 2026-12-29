defmodule AuthmkOAuthProvider.Repo.Migrations.CreateKnownBrowsers do
  @moduledoc false
  use Ecto.Migration

  # The browsers each user has signed in from (AuthmkOAuthProvider.LoginAlerts):
  # the hash of a random cookie, never the cookie itself.

  def change do
    create table(:known_browsers, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :browser_hash, :string, size: 64, null: false
      add :last_seen_at, :utc_datetime, null: false
      timestamps(type: :utc_datetime)
    end

    create unique_index(:known_browsers, [:user_id, :browser_hash])
  end
end
