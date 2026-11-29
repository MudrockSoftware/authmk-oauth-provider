defmodule AuthmkOAuthProvider.Realms.UserAttributeValue do
  @moduledoc """
  A user's value of a realm's user attribute. Values belong to the realm:
  another realm never sees them, and they go when the user leaves it.
  """

  use Ecto.Schema

  @primary_key {:id, Ecto.UUID, autogenerate: [version: 7]}
  @foreign_key_type Ecto.UUID

  @type t :: %__MODULE__{}

  schema "realm_user_attribute_values" do
    field :realm_id, Ecto.UUID
    field :attribute_id, Ecto.UUID
    field :user_id, Ecto.UUID
    field :position, :integer
    field :value, :string, redact: true
  end
end
