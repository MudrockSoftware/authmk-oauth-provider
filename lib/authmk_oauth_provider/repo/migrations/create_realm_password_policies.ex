defmodule AuthmkOAuthProvider.Repo.Migrations.CreateRealmPasswordPolicies do
  @moduledoc false
  use Ecto.Migration

  def change do
    create table(:realm_password_policies, primary_key: false) do
      add :realm_id, references(:realms, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :min_length, :integer, null: false
      add :max_length, :integer, null: false
      add :min_digits, :integer, null: false
      add :min_lowercase, :integer, null: false
      add :min_uppercase, :integer, null: false
      add :min_special, :integer, null: false
      add :not_username, :boolean, null: false
      add :not_email, :boolean, null: false
      add :history, :integer, null: false
      add :breached, :boolean, null: false
      timestamps(type: :utc_datetime)
    end
  end
end
