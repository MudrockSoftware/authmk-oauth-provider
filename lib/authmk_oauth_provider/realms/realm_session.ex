defmodule AuthmkOAuthProvider.Realms.RealmSession do
  @moduledoc """
  A sign-in through a realm, on one of authmk's (server-wide) sessions.

  The realm's clients only count a session as signed in while it has a
  realm session within the realm's lifetimes
  (`AuthmkOAuthProvider.Realms.Sessions`). It goes when the authmk session
  does.
  """

  use Ecto.Schema

  @primary_key {:id, Ecto.UUID, autogenerate: [version: 7]}
  @foreign_key_type Ecto.UUID

  @type t :: %__MODULE__{}

  schema "realm_sessions" do
    field :realm_id, Ecto.UUID
    field :session_id, Ecto.UUID
    field :user_id, Ecto.UUID
    field :remember_me, :boolean, default: false
    field :authenticated_at, :utc_datetime
    field :last_seen_at, :utc_datetime
  end
end
