defmodule AuthmkOAuthProvider.Mappers.Mapper do
  @moduledoc """
  A claim mapper: adds a claim to a realm's tokens, for every client of the
  realm, or for one (`oauth_client_id`).

    * `:user_attribute`: the user's `attribute` (a user profile attribute,
      or `email`, `email_verified`, `name`, `username`) as `claim`; its
      first value, or every value with `multivalued`.
    * `:hardcoded`: `value` as `claim`.
    * `:group_membership`: the names of the user's groups as `claim`, or
      their paths (`/staff/engineering`) with `full_path`.
    * `:audience`: `value` added to the access token's audience (`aud`).

  A mapper with a `scope` applies only when the client is granted that
  scope. `id_token` puts the claim in ID tokens and user info, and
  `access_token` in access tokens. `claim` may name a nested claim with
  dots (`org.team`). Protocol claims can't be mapped.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias AuthmkOAuthProvider.Scopes

  @primary_key {:id, Ecto.UUID, autogenerate: [version: 7]}
  @timestamps_opts [type: :utc_datetime]

  @type t :: %__MODULE__{}

  @kinds [:user_attribute, :hardcoded, :group_membership, :audience]

  # authmk sets these, or they mean something to the protocol.
  @reserved ~w(iss sub aud exp iat nbf jti azp nonce auth_time acr amr at_hash c_hash s_hash sid
               scope client_id typ cnf act may_act events)

  schema "claim_mappers" do
    field :realm_id, Ecto.UUID
    field :oauth_client_id, Ecto.UUID
    field :name, :string
    field :kind, Ecto.Enum, values: @kinds
    field :scope, :string
    field :claim, :string
    field :attribute, :string
    field :value, :string
    field :multivalued, :boolean, default: false
    field :full_path, :boolean, default: false
    field :id_token, :boolean, default: true
    field :access_token, :boolean, default: true
    timestamps()
  end

  @doc "The kinds of mapper."
  @spec kinds() :: [atom()]
  def kinds, do: @kinds

  @doc "Checks a mapper's fields for its kind."
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(mapper, attrs) do
    mapper
    |> cast(attrs, [
      :name,
      :kind,
      :scope,
      :claim,
      :attribute,
      :value,
      :multivalued,
      :full_path,
      :id_token,
      :access_token
    ])
    |> update_change(:name, &String.trim/1)
    |> update_change(:claim, &String.trim/1)
    |> update_change(:attribute, &String.trim/1)
    |> validate_required([:name, :kind])
    |> validate_length(:name, max: 255)
    |> validate_length(:attribute, max: 255)
    |> validate_length(:value, max: 2048)
    |> validate_inclusion(:scope, Scopes.all())
    |> by_kind()
    |> unique_constraint(:name, name: :claim_mappers_realm_id_oauth_client_id_name_index)
  end

  defp by_kind(changeset) do
    case get_field(changeset, :kind) do
      :user_attribute ->
        changeset |> validate_required([:claim, :attribute]) |> clear([:value]) |> claim()

      :hardcoded ->
        changeset |> validate_required([:claim, :value]) |> clear([:attribute]) |> claim()

      :group_membership ->
        changeset |> validate_required([:claim]) |> clear([:attribute, :value]) |> claim()

      :audience ->
        changeset
        |> validate_required([:value])
        |> clear([:claim, :attribute])
        |> put_change(:id_token, false)
        |> put_change(:access_token, true)

      nil ->
        changeset
    end
    |> validate_target()
  end

  defp clear(changeset, fields), do: Enum.reduce(fields, changeset, &put_change(&2, &1, nil))

  defp claim(changeset) do
    changeset
    |> validate_length(:claim, max: 255)
    |> validate_format(:claim, ~r/\A[A-Za-z0-9_:\-]+(\.[A-Za-z0-9_:\-]+)*\z/,
      message: "may hold letters, digits, _ - : and dots between parts"
    )
    |> validate_change(:claim, fn :claim, claim ->
      [top | _rest] = String.split(claim, ".")

      if top in @reserved,
        do: [claim: "is a protocol claim"],
        else: []
    end)
  end

  defp validate_target(changeset) do
    if get_field(changeset, :id_token) or get_field(changeset, :access_token),
      do: changeset,
      else: add_error(changeset, :id_token, "or access tokens: choose at least one")
  end
end
