defmodule AuthmkOAuthProvider.Repo.Migrations.CreateRealmUserAttributes do
  @moduledoc false
  use Ecto.Migration

  def change do
    create table(:realm_user_attributes, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :realm_id, references(:realms, type: :binary_id, on_delete: :delete_all), null: false
      add :name, :string, size: 64, null: false
      add :display_name, :string, size: 255
      add :position, :integer, null: false
      add :kind, :string, size: 16, null: false
      add :multivalued, :boolean, null: false
      add :registration, :string, size: 16, null: false
      add :account, :string, size: 16, null: false
      add :admin, :string, size: 16, null: false
      add :min_length, :integer
      add :max_length, :integer
      add :min_value, :bigint
      add :max_value, :bigint
      add :pattern, :string, size: 255
      add :pattern_error, :string, size: 255
      timestamps(type: :utc_datetime)
    end

    create unique_index(:realm_user_attributes, [:realm_id, :name])
  end
end
