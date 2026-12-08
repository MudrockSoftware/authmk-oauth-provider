defmodule AuthmkOAuthProvider.Repo.Migrations.CreateRealmLocalizationSettings do
  @moduledoc false
  use Ecto.Migration

  def change do
    create table(:realm_localization_settings, primary_key: false) do
      add :realm_id, references(:realms, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :default_locale, :string, size: 16, null: false
      # Space-separated locale codes.
      add :supported_locales, :string, size: 255, null: false
      timestamps(type: :utc_datetime)
    end
  end
end
