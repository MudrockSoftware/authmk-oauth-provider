defmodule AuthmkOAuthProvider.Repo.Migrations.CreateRealmOAuthSettings do
  @moduledoc false
  use Ecto.Migration

  def change do
    create table(:realm_oauth_settings, primary_key: false) do
      add :realm_id, references(:realms, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :access_token_lifespan, :integer, null: false
      add :id_token_lifespan, :integer
      add :refresh_token_lifespan, :integer
      add :code_lifespan, :integer, null: false
      add :client_registration, :string, size: 16, null: false
      timestamps(type: :utc_datetime)
    end
  end
end
