defmodule AuthmkOAuthProvider.Realms.Members do
  @moduledoc """
  Users in realms: organization members of the realm's organization.

  A user signs in only to realms they are an enabled member of
  (`AuthmkOAuthProvider.Realms.Policy`), and only those realms' clients
  get tokens for them (`access?/3`, the OAuth provider's
  `reference_access`).
  """

  alias Authmk.Plugins.Organization
  alias Authmk.Store
  alias AuthmkOAuthProvider.{Auth, Groups, Realms, Roles}
  alias AuthmkOAuthProvider.Realms.{Profile, Realm}

  @doc """
  Adds a user to a realm, with an organization `role` (`"member"` by
  default), and to the realm's default groups.
  """
  @spec add(Realm.t(), String.t(), String.t()) :: {:ok, struct()} | {:error, Authmk.Error.t()}
  def add(%Realm{id: realm_id} = realm, user_id, role \\ "member") do
    with {:ok, member} <- Organization.add_member(Auth, realm_id, user_id, role) do
      :ok = Groups.join_defaults(realm, user_id)
      {:ok, member}
    end
  end

  @doc "Takes a user out of a realm, with their profile values, roles, and groups there."
  @spec remove(Realm.t(), String.t()) :: {:ok, struct()} | {:error, Authmk.Error.t()}
  def remove(%Realm{id: realm_id} = realm, user_id) do
    with {:ok, member} <- Organization.remove_member(Auth, realm_id, user_id) do
      :ok = Profile.delete_values(realm, user_id)
      :ok = Roles.remove_user(realm, user_id)
      :ok = Groups.remove_user(realm, user_id)
      {:ok, member}
    end
  end

  @doc "The user's membership of the realm, or `nil`."
  @spec get(Realm.t() | String.t(), String.t()) :: struct() | nil
  def get(%Realm{id: realm_id}, user_id), do: get(realm_id, user_id)

  def get(realm_id, user_id),
    do: Store.get_by(Realms.ctx(), :member, organization_id: realm_id, user_id: user_id)

  @doc "Turns a user's membership on or off, without taking them out of the realm."
  @spec set_enabled(Realm.t(), String.t(), boolean()) ::
          {:ok, struct()} | {:error, :not_member | Authmk.Error.t()}
  def set_enabled(%Realm{} = realm, user_id, enabled) when is_boolean(enabled) do
    case get(realm, user_id) do
      nil -> {:error, :not_member}
      member -> Store.update(Realms.ctx(), :member, member, %{enabled: enabled})
    end
  end

  @doc "Whether the user is an enabled member of the realm with this id."
  @spec enabled_member?(String.t(), String.t()) :: boolean()
  def enabled_member?(realm_id, user_id) do
    case get(realm_id, user_id) do
      %{enabled: true} -> true
      _other -> false
    end
  end

  @doc """
  The OAuth provider's `reference_access`: a realm's clients are for its
  enabled members.
  """
  @spec access?(struct(), String.t(), Authmk.Context.t()) :: boolean()
  def access?(user, realm_id, _ctx), do: enabled_member?(realm_id, user.id)
end
