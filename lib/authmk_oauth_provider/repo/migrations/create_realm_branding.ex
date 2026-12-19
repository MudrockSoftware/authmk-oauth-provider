defmodule AuthmkOAuthProvider.Repo.Migrations.CreateRealmBranding do
  @moduledoc false
  use Ecto.Migration

  def change do
    create table(:realm_branding, primary_key: false) do
      add :realm_id, references(:realms, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :logo_url, :string, size: 2048
      add :primary_color, :string, size: 7
      add :primary_color_dark, :string, size: 7
      timestamps(type: :utc_datetime)
    end
  end
end
