defmodule AuthmkOAuthProvider.Realms.PasswordHistory do
  @moduledoc """
  A password a user has had, as its hash: for realm password policies that
  refuse recent passwords. The newest is the current password.
  """

  use Ecto.Schema

  @primary_key {:id, Ecto.UUID, autogenerate: [version: 7]}

  @type t :: %__MODULE__{}

  schema "password_history" do
    field :user_id, Ecto.UUID
    field :password_hash, :string, redact: true
    field :inserted_at, :utc_datetime_usec
  end
end
