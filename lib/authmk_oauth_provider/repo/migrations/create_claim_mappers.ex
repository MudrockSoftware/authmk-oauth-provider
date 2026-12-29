defmodule AuthmkOAuthProvider.Repo.Migrations.CreateClaimMappers do
  @moduledoc false
  use Ecto.Migration

  def change do
    create table(:claim_mappers, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :realm_id, references(:realms, type: :binary_id, on_delete: :delete_all), null: false
      # Set for one client's mappers; empty for the realm's (every client).
      add :oauth_client_id, references(:oauth_clients, type: :binary_id, on_delete: :delete_all)
      add :name, :string, size: 255, null: false
      add :kind, :string, size: 32, null: false
      # Applied only when this scope is granted; empty for always.
      add :scope, :string, size: 255
      add :claim, :string, size: 255
      add :attribute, :string, size: 255
      add :value, :string, size: 2048
      add :multivalued, :boolean, null: false
      add :full_path, :boolean, null: false
      add :id_token, :boolean, null: false
      add :access_token, :boolean, null: false
      timestamps(type: :utc_datetime)
    end

    # Realm mappers (no client) are kept unique by AuthmkOAuthProvider.Mappers.
    create unique_index(:claim_mappers, [:realm_id, :oauth_client_id, :name])
    create index(:claim_mappers, [:oauth_client_id])
  end
end
