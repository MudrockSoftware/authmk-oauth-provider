defmodule AuthmkOAuthProvider.Repo.Migrations.CreateRealmEmailSettings do
  @moduledoc false
  use Ecto.Migration

  def change do
    create table(:realm_email_settings, primary_key: false) do
      add :realm_id, references(:realms, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :from_address, :string, size: 254
      add :from_name, :string, size: 100
      add :reply_to, :string, size: 254
      add :smtp_host, :string, size: 253
      add :smtp_port, :integer, null: false
      add :smtp_security, :string, size: 16, null: false
      add :smtp_username, :string, size: 255
      # authmk's encryption of up to 512 bytes, base64.
      add :smtp_password_encrypted, :string, size: 1024
      timestamps(type: :utc_datetime)
    end
  end
end
