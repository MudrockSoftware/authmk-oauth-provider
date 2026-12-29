defmodule AuthmkOAuthProvider.Roles.Composite do
  @moduledoc "A composite role's child: holding `role_id` gives `child_id` too."

  use Ecto.Schema

  @primary_key false

  @type t :: %__MODULE__{}

  schema "role_composites" do
    field :role_id, Ecto.UUID, primary_key: true
    field :child_id, Ecto.UUID, primary_key: true
  end
end
