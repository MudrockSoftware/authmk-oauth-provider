defmodule AuthmkOAuthProvider.Repo.Migrations.CreateGroupMembers do
  @moduledoc false
  use Ecto.Migration

  def change do
    create table(:group_members, primary_key: false) do
      add :group_id, references(:groups, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:group_members, [:user_id])
  end
end
