defmodule AuthmkOAuthProvider.Repo.Migrations.CreateUserRoles do
  @moduledoc false
  use Ecto.Migration

  def change do
    # Roles given to a user directly (not through a group or a composite).
    create table(:user_roles, primary_key: false) do
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :role_id, references(:roles, type: :binary_id, on_delete: :delete_all),
        primary_key: true
    end

    create index(:user_roles, [:role_id])
  end
end
