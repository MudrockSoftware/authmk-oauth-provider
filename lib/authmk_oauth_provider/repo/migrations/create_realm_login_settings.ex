defmodule AuthmkOAuthProvider.Repo.Migrations.CreateRealmLoginSettings do
  @moduledoc false
  use Ecto.Migration

  def change do
    create table(:realm_login_settings, primary_key: false) do
      add :realm_id, references(:realms, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :registration_allowed, :boolean, null: false
      add :reset_password_allowed, :boolean, null: false
      add :verify_email, :boolean, null: false
      timestamps(type: :utc_datetime)
    end
  end
end
