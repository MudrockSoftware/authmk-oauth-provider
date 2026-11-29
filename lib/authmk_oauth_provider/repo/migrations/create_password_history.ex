defmodule AuthmkOAuthProvider.Repo.Migrations.CreatePasswordHistory do
  @moduledoc false
  use Ecto.Migration

  def change do
    create table(:password_history, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :password_hash, :string, size: 255, null: false
      add :inserted_at, :utc_datetime_usec, null: false
    end

    create index(:password_history, [:user_id])
  end
end
