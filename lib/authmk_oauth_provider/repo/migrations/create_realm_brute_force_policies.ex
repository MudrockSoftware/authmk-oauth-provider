defmodule AuthmkOAuthProvider.Repo.Migrations.CreateRealmBruteForcePolicies do
  @moduledoc false
  use Ecto.Migration

  def change do
    create table(:realm_brute_force_policies, primary_key: false) do
      add :realm_id, references(:realms, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :enabled, :boolean, null: false
      add :max_failures, :integer, null: false
      add :wait_increment, :integer, null: false
      add :max_wait, :integer, null: false
      add :failure_reset, :integer, null: false
      add :permanent_lockout, :boolean, null: false
      add :max_temporary_lockouts, :integer, null: false
      timestamps(type: :utc_datetime)
    end
  end
end
