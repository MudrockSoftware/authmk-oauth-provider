defmodule AuthmkOAuthProvider.Repo.Migrations.CreateRealms do
  @moduledoc false
  use Ecto.Migration

  def change do
    # The id is the realm's organization's id.
    create table(:realms, primary_key: false) do
      add :id, references(:organizations, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :name, :string, size: 64, null: false
      add :display_name, :string, size: 255
      add :enabled, :boolean, null: false, default: true
      add :frontend_url, :string, size: 2000
      add :session_idle_timeout, :integer, null: false
      add :session_max_lifespan, :integer, null: false
      add :remember_me, :boolean, null: false, default: false
      add :remember_me_idle_timeout, :integer
      add :remember_me_max_lifespan, :integer
      timestamps(type: :utc_datetime)
    end

    create unique_index(:realms, [:name])
  end
end
