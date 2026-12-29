defmodule AuthmkOAuthProvider.Repo.Migrations.CreateGroups do
  @moduledoc false
  use Ecto.Migration

  def change do
    create table(:groups, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :realm_id, references(:realms, type: :binary_id, on_delete: :delete_all), null: false
      add :parent_id, references(:groups, type: :binary_id, on_delete: :delete_all)
      add :name, :string, size: 255, null: false
      # New members of the realm join it.
      add :default, :boolean, null: false
      timestamps(type: :utc_datetime)
    end

    # Top-level groups (no parent) are kept unique by AuthmkOAuthProvider.Groups.
    create unique_index(:groups, [:realm_id, :parent_id, :name])
    create index(:groups, [:parent_id])
  end
end
