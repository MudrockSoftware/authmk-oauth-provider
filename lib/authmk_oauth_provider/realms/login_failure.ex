defmodule AuthmkOAuthProvider.Realms.LoginFailure do
  @moduledoc """
  A user's failed sign-ins through a realm, and the lockout they led to
  (`AuthmkOAuthProvider.Realms.Lockouts`).
  """

  use Ecto.Schema

  @primary_key {:id, Ecto.UUID, autogenerate: [version: 7]}

  @type t :: %__MODULE__{}

  schema "realm_login_failures" do
    field :realm_id, Ecto.UUID
    field :user_id, Ecto.UUID
    field :failures, :integer, default: 0
    field :temporary_lockouts, :integer, default: 0
    field :last_failure_at, :utc_datetime
    field :locked_until, :utc_datetime
    field :permanently_locked, :boolean, default: false
  end
end
