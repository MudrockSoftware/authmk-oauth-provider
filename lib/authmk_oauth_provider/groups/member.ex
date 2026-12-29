defmodule AuthmkOAuthProvider.Groups.Member do
  @moduledoc "A user in a group."

  use Ecto.Schema

  @primary_key false
  @timestamps_opts [type: :utc_datetime, updated_at: false]

  @type t :: %__MODULE__{}

  schema "group_members" do
    field :group_id, Ecto.UUID, primary_key: true
    field :user_id, Ecto.UUID, primary_key: true
    timestamps()
  end
end
