defmodule AuthmkOAuthProvider.Repo.Migrations.AddAuthmkPasskeys do
  @moduledoc false
  use Ecto.Migration

  # authmk's Passkey plugin (authmk 1.2.3): WebAuthn credentials, looked up
  # by the hash of their id. The same on SQLite, PostgreSQL, and MySQL
  # (ROADMAP.md, A2).

  def change do
    create table(:passkeys, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :name, :string
      add :credential_id, :text, null: false
      add :credential_id_hash, :string, null: false
      add :public_key, :text, null: false
      add :counter, :integer, null: false, default: 0
      add :device_type, :string
      add :backed_up, :boolean, null: false, default: false
      add :transports, :string
      add :aaguid, :string
      timestamps(type: :utc_datetime_usec)
    end

    create index(:passkeys, [:user_id], name: :passkeys_user_id_index)

    create unique_index(:passkeys, [:credential_id_hash],
             name: :passkeys_credential_id_hash_index
           )
  end
end
