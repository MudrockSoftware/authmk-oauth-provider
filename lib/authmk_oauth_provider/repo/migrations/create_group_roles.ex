defmodule AuthmkOAuthProvider.Repo.Migrations.CreateGroupRoles do
  @moduledoc false
  use Ecto.Migration

  def change do
    # Roles a group's members, and its subgroups' members, have.
    create table(:group_roles, primary_key: false) do
      add :group_id, references(:groups, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :role_id, references(:roles, type: :binary_id, on_delete: :delete_all),
        primary_key: true
    end

    create index(:group_roles, [:role_id])
  end
end
