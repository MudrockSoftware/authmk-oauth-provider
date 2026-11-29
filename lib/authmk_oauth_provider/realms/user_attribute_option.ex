defmodule AuthmkOAuthProvider.Realms.UserAttributeOption do
  @moduledoc """
  One of the values a user attribute allows
  (`AuthmkOAuthProvider.Realms.UserAttribute`).
  """

  use Ecto.Schema

  @primary_key {:id, Ecto.UUID, autogenerate: [version: 7]}
  @foreign_key_type Ecto.UUID

  @type t :: %__MODULE__{}

  schema "realm_user_attribute_options" do
    field :attribute_id, Ecto.UUID
    field :value, :string
    field :position, :integer
  end
end
