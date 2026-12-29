defmodule AuthmkOAuthProvider.Repo.Migrations.CreateRoleComposites do
  @moduledoc false
  use Ecto.Migration

  def change do
    # A composite role gives its child roles too.
    create table(:role_composites, primary_key: false) do
      add :role_id, references(:roles, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :child_id, references(:roles, type: :binary_id, on_delete: :delete_all),
        primary_key: true
    end

    create index(:role_composites, [:child_id])
  end
end
