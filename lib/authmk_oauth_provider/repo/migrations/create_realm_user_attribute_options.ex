defmodule AuthmkOAuthProvider.Repo.Migrations.CreateRealmUserAttributeOptions do
  @moduledoc false
  use Ecto.Migration

  def change do
    create table(:realm_user_attribute_options, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :attribute_id,
          references(:realm_user_attributes, type: :binary_id, on_delete: :delete_all),
          null: false

      add :value, :string, size: 255, null: false
      add :position, :integer, null: false
    end

    create unique_index(:realm_user_attribute_options, [:attribute_id, :value])
  end
end
