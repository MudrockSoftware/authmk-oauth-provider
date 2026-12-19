defmodule AuthmkOAuthProvider.Repo.Migrations.AddAuthmkTwoFactor do
  @moduledoc false
  use Ecto.Migration

  # authmk's TwoFactor plugin (authmk 1.2.2): a flag on users and the
  # encrypted TOTP secrets and backup codes. The same on SQLite,
  # PostgreSQL, and MySQL (ROADMAP.md, A2).

  def change do
    alter table(:users) do
      add :two_factor_enabled, :boolean, default: false
    end

    create table(:two_factors, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :secret, :text, null: false
      add :backup_codes, :text, null: false
      add :totp_last_step, :integer
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:two_factors, [:user_id], name: :two_factors_user_id_index)
  end
end
