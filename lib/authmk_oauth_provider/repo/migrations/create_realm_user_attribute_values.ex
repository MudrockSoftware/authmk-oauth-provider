defmodule AuthmkOAuthProvider.Repo.Migrations.CreateRealmUserAttributeValues do
  @moduledoc false
  use Ecto.Migration

  def change do
    create table(:realm_user_attribute_values, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :realm_id, references(:realms, type: :binary_id, on_delete: :delete_all), null: false

      add :attribute_id,
          references(:realm_user_attributes, type: :binary_id, on_delete: :delete_all),
          null: false

      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :position, :integer, null: false
      add :value, :string, size: 2048, null: false
    end

    create unique_index(:realm_user_attribute_values, [:attribute_id, :user_id, :position])
    create index(:realm_user_attribute_values, [:realm_id, :user_id])
    create index(:realm_user_attribute_values, [:user_id])
  end
end
