defmodule AuthmkOAuthProvider.Repo.Migrations.CreateRealmClientSettings do
  @moduledoc false
  use Ecto.Migration

  def change do
    create table(:realm_client_settings, primary_key: false) do
      # The authmk client (`oauth_clients`) these settings are for.
      add :client_id, references(:oauth_clients, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :realm_id, references(:realms, type: :binary_id, on_delete: :delete_all), null: false
      add :kind, :string, size: 16, null: false
      add :web_origins, :text
      add :standard_flow, :boolean, null: false
      add :service_accounts, :boolean, null: false
      add :access_token_lifespan, :integer
      add :id_token_lifespan, :integer
      add :refresh_token_lifespan, :integer
      add :code_lifespan, :integer
      add :signing_algorithm, :string, size: 16
      add :require_par, :boolean, null: false
      timestamps(type: :utc_datetime)
    end

    create index(:realm_client_settings, [:realm_id])
  end
end
