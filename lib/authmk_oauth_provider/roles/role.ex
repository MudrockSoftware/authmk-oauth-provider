defmodule AuthmkOAuthProvider.Roles.Role do
  @moduledoc """
  A role in a realm: a realm role, or one of a client's roles
  (`oauth_client_id` set). Tokens list realm roles in `realm_access` and
  client roles in `resource_access` under the client's `client_id`.

  A `default` role is held by every member of the realm. A composite role
  gives its child roles too (`AuthmkOAuthProvider.Roles.Composite`).
  """

  use Ecto.Schema

  import Ecto.Changeset

  @primary_key {:id, Ecto.UUID, autogenerate: [version: 7]}
  @timestamps_opts [type: :utc_datetime]

  @type t :: %__MODULE__{}

  schema "roles" do
    field :realm_id, Ecto.UUID
    field :oauth_client_id, Ecto.UUID
    field :name, :string
    field :description, :string
    field :default, :boolean, default: false
    timestamps()
  end

  @doc "Checks a role's name, description, and default flag."
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(role, attrs) do
    role
    |> cast(attrs, [:name, :description, :default])
    |> update_change(:name, &String.trim/1)
    |> validate_required([:name])
    |> validate_length(:name, max: 255)
    |> validate_length(:description, max: 1024)
    |> unique_constraint(:name, name: :roles_realm_id_oauth_client_id_name_index)
  end
end
