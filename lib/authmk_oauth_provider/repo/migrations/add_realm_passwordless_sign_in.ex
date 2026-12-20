defmodule AuthmkOAuthProvider.Repo.Migrations.AddRealmPasswordlessSignIn do
  @moduledoc false
  use Ecto.Migration

  # Signing in with a link or a code sent by email, per realm
  # (Realms.LoginSettings). Off unless a realm turns it on.

  def change do
    alter table(:realm_login_settings) do
      add :magic_link, :boolean, null: false, default: false
      add :email_code, :boolean, null: false, default: false
    end
  end
end
