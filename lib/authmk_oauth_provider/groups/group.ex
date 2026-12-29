defmodule AuthmkOAuthProvider.Groups.Group do
  @moduledoc """
  A group in a realm, possibly inside another (`parent_id`). Members of a
  group hold its roles and its parent groups' roles. New members of the
  realm join its `default` groups.
  """

  use Ecto.Schema

  import Ecto.Changeset

  @primary_key {:id, Ecto.UUID, autogenerate: [version: 7]}
  @timestamps_opts [type: :utc_datetime]

  @type t :: %__MODULE__{}

  schema "groups" do
    field :realm_id, Ecto.UUID
    field :parent_id, Ecto.UUID
    field :name, :string
    field :default, :boolean, default: false
    timestamps()
  end

  @doc "Checks a group's name (no `/`: it separates groups in paths) and default flag."
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(group, attrs) do
    group
    |> cast(attrs, [:name, :default])
    |> update_change(:name, &String.trim/1)
    |> validate_required([:name])
    |> validate_length(:name, max: 255)
    |> validate_format(:name, ~r{\A[^/]+\z}, message: "can't contain /")
    |> unique_constraint(:name, name: :groups_realm_id_parent_id_name_index)
  end
end
