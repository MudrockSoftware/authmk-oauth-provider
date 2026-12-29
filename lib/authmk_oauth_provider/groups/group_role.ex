defmodule AuthmkOAuthProvider.Groups.GroupRole do
  @moduledoc "A role a group's members (and its subgroups' members) hold."

  use Ecto.Schema

  @primary_key false

  @type t :: %__MODULE__{}

  schema "group_roles" do
    field :group_id, Ecto.UUID, primary_key: true
    field :role_id, Ecto.UUID, primary_key: true
  end
end
