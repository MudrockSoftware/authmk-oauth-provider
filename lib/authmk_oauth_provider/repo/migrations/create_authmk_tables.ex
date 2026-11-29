defmodule AuthmkOAuthProvider.Repo.Migrations.CreateAuthmkTables do
  @moduledoc false
  use Ecto.Migration

  # authmk's tables (AuthmkOAuthProvider.Auth), as authmk 1.2.2 renders
  # them: the same on SQLite, PostgreSQL, and MySQL. Shipped: never edit it;
  # later schema changes are new migrations (ROADMAP.md, A2).

  def up do
    create table(:users, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :ban_expires, :utc_datetime_usec
      add :ban_reason, :string
      add :banned, :boolean, default: false
      add :display_username, :string
      add :email, :string, null: false
      add :email_verified, :boolean, null: false, default: false
      add :image, :text
      add :name, :string, null: false
      add :role, :string, default: "user"
      add :username, :string
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:users, [:email], name: :users_email_index)

    create unique_index(:users, [:username], name: :users_username_index)

    create table(:accounts, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :access_token, :text
      add :access_token_expires_at, :utc_datetime_usec
      add :account_id, :string, null: false
      add :id_token, :text
      add :password, :string
      add :provider_id, :string, null: false
      add :refresh_token, :text
      add :refresh_token_expires_at, :utc_datetime_usec
      add :scope, :text
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:accounts, [:provider_id, :account_id],
             name: :accounts_provider_id_account_id_index
           )

    create index(:accounts, [:user_id], name: :accounts_user_id_index)

    create table(:organizations, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :logo, :text
      add :metadata, :map
      add :name, :string, null: false
      add :slug, :string, null: false
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:organizations, [:slug], name: :organizations_slug_index)

    create table(:invitations, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :email, :string, null: false
      add :expires_at, :utc_datetime_usec, null: false
      add :inviter_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false

      add :organization_id, references(:organizations, type: :binary_id, on_delete: :delete_all),
        null: false

      add :role, :string, null: false
      add :status, :string, null: false, default: "pending"
      timestamps(type: :utc_datetime_usec)
    end

    create index(:invitations, [:email], name: :invitations_email_index)

    create index(:invitations, [:organization_id], name: :invitations_organization_id_index)

    create table(:jwks, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :algorithm, :string, null: false
      add :private_key, :text, null: false
      add :public_key, :text, null: false
      add :tenant, :string
      timestamps(type: :utc_datetime_usec)
    end

    create index(:jwks, [:tenant], name: :jwks_tenant_index)

    create table(:members, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :enabled, :boolean, default: true

      add :organization_id, references(:organizations, type: :binary_id, on_delete: :delete_all),
        null: false

      add :role, :string, null: false
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      timestamps(type: :utc_datetime_usec)
    end

    create index(:members, [:organization_id], name: :members_organization_id_index)

    create unique_index(:members, [:organization_id, :user_id],
             name: :members_organization_id_user_id_index
           )

    create index(:members, [:user_id], name: :members_user_id_index)

    create table(:oauth_clients, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :application_type, :string, null: false, default: "web"
      add :backchannel_logout_uri, :string
      add :client_id, :string, null: false
      add :client_secret, :string
      add :contacts, :text
      add :disabled, :boolean, null: false, default: false
      add :dpop_bound_access_tokens, :boolean, null: false, default: false
      add :grant_types, :text, null: false
      add :icon, :string
      add :jwks, :text
      add :jwks_uri, :string
      add :metadata, :text
      add :metadata_document_expires_at, :utc_datetime_usec
      add :name, :string
      add :policy_uri, :string
      add :post_logout_redirect_uris, :text
      add :redirect_uris, :text
      add :reference_id, :string
      add :require_pkce, :boolean, null: false, default: true
      add :response_types, :text
      add :scopes, :text
      add :skip_consent, :boolean, null: false, default: false
      add :software_id, :string
      add :software_statement, :text
      add :software_version, :string
      add :subject_type, :string
      add :token_endpoint_auth_method, :string, null: false
      add :tos_uri, :string
      add :uri, :string
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all)
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:oauth_clients, [:reference_id, :client_id],
             name: :oauth_clients_reference_id_client_id_index
           )

    create index(:oauth_clients, [:user_id], name: :oauth_clients_user_id_index)

    create table(:oauth_access_tokens, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :dpop_jkt, :string
      add :expires_at, :utc_datetime_usec, null: false
      add :oauth_client_id, references(:oauth_clients, type: :binary_id, on_delete: :delete_all)
      add :reference_id, :string
      add :refresh_token_id, :string
      add :resource, :string
      add :scopes, :text
      add :session_id, :string
      add :token, :string, null: false
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all)
      timestamps(type: :utc_datetime_usec)
    end

    create index(:oauth_access_tokens, [:oauth_client_id],
             name: :oauth_access_tokens_oauth_client_id_index
           )

    create index(:oauth_access_tokens, [:refresh_token_id],
             name: :oauth_access_tokens_refresh_token_id_index
           )

    create index(:oauth_access_tokens, [:session_id], name: :oauth_access_tokens_session_id_index)

    create unique_index(:oauth_access_tokens, [:token], name: :oauth_access_tokens_token_index)

    create index(:oauth_access_tokens, [:user_id], name: :oauth_access_tokens_user_id_index)

    create table(:oauth_assertions, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :expires_at, :utc_datetime_usec, null: false
      add :key, :string, null: false
      timestamps(type: :utc_datetime_usec)
    end

    create index(:oauth_assertions, [:expires_at], name: :oauth_assertions_expires_at_index)

    create unique_index(:oauth_assertions, [:key], name: :oauth_assertions_key_index)

    create table(:oauth_consents, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :oauth_client_id, references(:oauth_clients, type: :binary_id, on_delete: :delete_all)
      add :reference_id, :string
      add :scopes, :text, null: false
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all)
      timestamps(type: :utc_datetime_usec)
    end

    create index(:oauth_consents, [:oauth_client_id], name: :oauth_consents_oauth_client_id_index)

    create index(:oauth_consents, [:user_id], name: :oauth_consents_user_id_index)

    create table(:oauth_refresh_tokens, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :auth_time, :utc_datetime_usec
      add :dpop_jkt, :string
      add :expires_at, :utc_datetime_usec, null: false
      add :family_id, :string
      add :oauth_client_id, references(:oauth_clients, type: :binary_id, on_delete: :delete_all)
      add :reference_id, :string
      add :resource, :string
      add :revoked_at, :utc_datetime_usec
      add :scopes, :text
      add :session_id, :string
      add :token, :string, null: false
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all)
      timestamps(type: :utc_datetime_usec)
    end

    create index(:oauth_refresh_tokens, [:family_id], name: :oauth_refresh_tokens_family_id_index)

    create index(:oauth_refresh_tokens, [:oauth_client_id],
             name: :oauth_refresh_tokens_oauth_client_id_index
           )

    create index(:oauth_refresh_tokens, [:session_id],
             name: :oauth_refresh_tokens_session_id_index
           )

    create unique_index(:oauth_refresh_tokens, [:token], name: :oauth_refresh_tokens_token_index)

    create index(:oauth_refresh_tokens, [:user_id], name: :oauth_refresh_tokens_user_id_index)

    create table(:sessions, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :active_organization_id, :string
      add :expires_at, :utc_datetime_usec, null: false
      add :impersonated_by_id, references(:users, type: :binary_id, on_delete: :delete_all)
      add :ip_address, :string
      add :token, :string, null: false
      add :user_agent, :text
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:sessions, [:token], name: :sessions_token_index)

    create index(:sessions, [:user_id], name: :sessions_user_id_index)

    create table(:verifications, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :expires_at, :utc_datetime_usec, null: false
      add :identifier, :string, null: false
      add :value, :text, null: false
      timestamps(type: :utc_datetime_usec)
    end

    create index(:verifications, [:identifier], name: :verifications_identifier_index)
  end

  def down do
    drop table(:verifications)

    drop table(:sessions)

    drop table(:oauth_refresh_tokens)

    drop table(:oauth_consents)

    drop table(:oauth_assertions)

    drop table(:oauth_access_tokens)

    drop table(:oauth_clients)

    drop table(:members)

    drop table(:jwks)

    drop table(:invitations)

    drop table(:organizations)

    drop table(:accounts)

    drop table(:users)
  end
end
