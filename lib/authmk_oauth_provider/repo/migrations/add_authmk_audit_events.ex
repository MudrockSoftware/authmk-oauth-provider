defmodule AuthmkOAuthProvider.Repo.Migrations.AddAuthmkAuditEvents do
  @moduledoc false
  use Ecto.Migration

  # authmk's AuditLog plugin with `tenants: true` (authmk 1.3.0): the realm
  # is the event's tenant. No foreign keys: events outlive what they're
  # about. The same on SQLite, PostgreSQL, and MySQL (ROADMAP.md, A2).

  def change do
    create table(:audit_events, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :event, :string, size: 255, null: false
      add :user_id, :string, size: 64
      add :actor_id, :string, size: 64
      add :actor_type, :string, size: 32
      add :organization_id, :string, size: 64
      add :tenant, :string, size: 64
      add :ip_address, :string, size: 64
      add :user_agent, :text
      add :metadata, :text
      timestamps(type: :utc_datetime_usec)
    end

    create index(:audit_events, [:event], name: :audit_events_event_index)
    create index(:audit_events, [:user_id], name: :audit_events_user_id_index)
    create index(:audit_events, [:organization_id], name: :audit_events_organization_id_index)
    create index(:audit_events, [:tenant], name: :audit_events_tenant_index)
    create index(:audit_events, [:inserted_at], name: :audit_events_inserted_at_index)
  end
end
