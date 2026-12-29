defmodule AuthmkOAuthProvider.Repo.Migrations.AddRealmSignInOptions do
  @moduledoc false
  use Ecto.Migration

  # Per realm (Realms.LoginSettings): signing in with a link or a code sent
  # by email, or with a passkey, and emails about new sign-ins. Off unless
  # a realm turns them on.

  def change do
    alter table(:realm_login_settings) do
      add :magic_link, :boolean, null: false, default: false
      add :email_code, :boolean, null: false, default: false
      add :passkeys, :boolean, null: false, default: false
      add :login_alerts, :boolean, null: false, default: false
    end
  end
end
