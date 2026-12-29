defmodule AuthmkOAuthProvider.Repo.Migrations.CreateRoles do
  @moduledoc false
  use Ecto.Migration

  def change do
    create table(:roles, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :realm_id, references(:realms, type: :binary_id, on_delete: :delete_all), null: false
      # Set for a client's roles; empty for realm roles.
      add :oauth_client_id, references(:oauth_clients, type: :binary_id, on_delete: :delete_all)
      add :name, :string, size: 255, null: false
      add :description, :string, size: 1024
      # Given to users when they join the realm.
      add :default, :boolean, null: false
      timestamps(type: :utc_datetime)
    end

    # Realm roles (no client) are kept unique by AuthmkOAuthProvider.Roles:
    # databases treat empty values in a unique index as different.
    create unique_index(:roles, [:realm_id, :oauth_client_id, :name])
    create index(:roles, [:oauth_client_id])
  end
end
