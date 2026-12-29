defmodule AuthmkOAuthProvider.Roles.UserRole do
  @moduledoc "A role given to a user directly."

  use Ecto.Schema

  @primary_key false

  @type t :: %__MODULE__{}

  schema "user_roles" do
    field :user_id, Ecto.UUID, primary_key: true
    field :role_id, Ecto.UUID, primary_key: true
  end
end
