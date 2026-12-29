defmodule AuthmkOAuthProvider.Roles do
  @moduledoc """
  A realm's roles: realm roles and client roles, composites, roles given
  to users, and the roles a user holds in the end (`effective/2`).

  A member holds the roles given to them, their groups' roles (with the
  groups those are inside), the realm's default roles, and every role
  those are composites of.
  """

  import Ecto.Query

  alias AuthmkOAuthProvider.{Clients, Groups, Repo}
  alias AuthmkOAuthProvider.Clients.Client
  alias AuthmkOAuthProvider.Groups.GroupRole
  alias AuthmkOAuthProvider.Realms.Realm
  alias AuthmkOAuthProvider.Roles.{Composite, Role, UserRole}

  @type effective :: %{realm: [String.t()], clients: %{String.t() => [String.t()]}}

  @doc "The realm's roles, or a client's roles with `client`, by name."
  @spec list(Realm.t(), Client.t() | nil) :: [Role.t()]
  def list(%Realm{id: realm_id}, client \\ nil) do
    Role
    |> where([r], r.realm_id == ^realm_id)
    |> of_client(client && client.id)
    |> order_by([r], r.name)
    |> Repo.all()
  end

  @doc "Every role of the realm, clients' roles included."
  @spec list_all(Realm.t()) :: [Role.t()]
  def list_all(%Realm{id: realm_id}),
    do: Repo.all(from(r in Role, where: r.realm_id == ^realm_id, order_by: r.name))

  @doc "A role of the realm by id, or `nil`."
  @spec get(Realm.t(), String.t()) :: Role.t() | nil
  def get(%Realm{id: realm_id}, id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> Repo.get_by(Role, id: id, realm_id: realm_id)
      :error -> nil
    end
  end

  @doc "A realm role (or a client's role, with `client`) by name, or `nil`."
  @spec get_by_name(Realm.t(), Client.t() | nil, String.t()) :: Role.t() | nil
  def get_by_name(%Realm{id: realm_id}, client, name),
    do: by_name(realm_id, client && client.id, name)

  defp by_name(realm_id, client_id, name) do
    Role
    |> where([r], r.realm_id == ^realm_id and r.name == ^name)
    |> of_client(client_id)
    |> Repo.one()
  end

  @doc "Makes a realm role, or a role of `client`."
  @spec create(Realm.t(), map(), Client.t() | nil) ::
          {:ok, Role.t()} | {:error, Ecto.Changeset.t()}
  def create(%Realm{id: realm_id}, attrs, client \\ nil) do
    changeset =
      Role.changeset(%Role{realm_id: realm_id, oauth_client_id: client && client.id}, attrs)

    with {:ok, changeset} <- name_free(changeset), do: Repo.insert(changeset)
  end

  @doc "Changes a role's name, description, or default flag."
  @spec update(Role.t(), map()) :: {:ok, Role.t()} | {:error, Ecto.Changeset.t()}
  def update(%Role{} = role, attrs) do
    with {:ok, changeset} <- name_free(Role.changeset(role, attrs)), do: Repo.update(changeset)
  end

  @doc "Deletes a role: nobody holds it any more."
  @spec delete(Role.t()) :: {:ok, Role.t()} | {:error, Ecto.Changeset.t()}
  def delete(%Role{} = role), do: Repo.delete(role)

  # Unique indexes see an empty client as different from every other, so
  # realm roles are checked here.
  defp name_free(%Ecto.Changeset{valid?: false} = changeset), do: {:error, changeset}

  defp name_free(%Ecto.Changeset{data: role} = changeset) do
    name = Ecto.Changeset.get_field(changeset, :name)

    case by_name(role.realm_id, role.oauth_client_id, name) do
      %Role{id: id} when id != role.id ->
        {:error, Ecto.Changeset.add_error(changeset, :name, "has already been taken")}

      _free ->
        {:ok, changeset}
    end
  end

  @doc "The roles a composite role gives, by name."
  @spec composites(Role.t()) :: [Role.t()]
  def composites(%Role{id: id}) do
    Repo.all(
      from(r in Role,
        join: c in Composite,
        on: c.child_id == r.id,
        where: c.role_id == ^id,
        order_by: r.name
      )
    )
  end

  @doc "Makes `role` give `child` too. Both are the same realm's; a role can't contain itself."
  @spec add_composite(Role.t(), Role.t()) :: :ok | {:error, :invalid}
  def add_composite(%Role{realm_id: realm, id: id}, %Role{realm_id: realm, id: child})
      when id != child do
    Repo.insert_all(Composite, [%{role_id: id, child_id: child}], on_conflict: :nothing)
    :ok
  end

  def add_composite(_role, _child), do: {:error, :invalid}

  @doc "Stops `role` giving `child`."
  @spec remove_composite(Role.t(), Role.t()) :: :ok
  def remove_composite(%Role{id: id}, %Role{id: child}) do
    Repo.delete_all(from(c in Composite, where: c.role_id == ^id and c.child_id == ^child))
    :ok
  end

  @doc "The roles given to a user directly in the realm."
  @spec user_roles(Realm.t(), String.t()) :: [Role.t()]
  def user_roles(%Realm{id: realm_id}, user_id) do
    Repo.all(
      from(r in Role,
        join: u in UserRole,
        on: u.role_id == r.id,
        where: u.user_id == ^user_id and r.realm_id == ^realm_id,
        order_by: r.name
      )
    )
  end

  @doc "Gives a user a role of the realm."
  @spec grant(Realm.t(), String.t(), Role.t()) :: :ok | {:error, :invalid}
  def grant(%Realm{id: realm_id}, user_id, %Role{realm_id: realm_id, id: role_id}) do
    Repo.insert_all(UserRole, [%{user_id: user_id, role_id: role_id}], on_conflict: :nothing)
    :ok
  end

  def grant(_realm, _user_id, _role), do: {:error, :invalid}

  @doc "Takes a role given directly back from a user."
  @spec revoke(String.t(), Role.t()) :: :ok
  def revoke(user_id, %Role{id: role_id}) do
    Repo.delete_all(from(u in UserRole, where: u.user_id == ^user_id and u.role_id == ^role_id))
    :ok
  end

  @doc "Takes every role of the realm given directly back from a user (they left it)."
  @spec remove_user(Realm.t(), String.t()) :: :ok
  def remove_user(%Realm{id: realm_id}, user_id) do
    roles = from(r in Role, where: r.realm_id == ^realm_id, select: r.id)

    Repo.delete_all(
      from(u in UserRole, where: u.user_id == ^user_id and u.role_id in subquery(roles))
    )

    :ok
  end

  @doc """
  The roles a member holds in the end, by name: realm roles, and client
  roles by `client_id`.
  """
  @spec effective(Realm.t(), String.t()) :: effective()
  def effective(%Realm{id: realm_id} = realm, user_id) do
    group_ids = Groups.ids_with_ancestors(realm, user_id)

    held =
      Repo.all(
        from(r in Role,
          left_join: u in UserRole,
          on: u.role_id == r.id and u.user_id == ^user_id,
          left_join: g in GroupRole,
          on: g.role_id == r.id and g.group_id in ^group_ids,
          where:
            r.realm_id == ^realm_id and
              (r.default or not is_nil(u.role_id) or not is_nil(g.role_id)),
          distinct: true,
          select: r.id
        )
      )

    roles = Map.new(list_all(realm), &{&1.id, &1})
    ids = expand(held, composites_of(realm_id), %{})
    clients = Map.new(Clients.list(realm), &{&1.id, &1.client_id})

    ids
    |> Enum.map(&roles[&1])
    |> Enum.reject(&is_nil/1)
    |> Enum.reduce(%{realm: [], clients: %{}}, fn
      %Role{oauth_client_id: nil, name: name}, acc ->
        %{acc | realm: [name | acc.realm]}

      %Role{oauth_client_id: client, name: name}, acc ->
        case clients[client] do
          nil -> acc
          client_id -> %{acc | clients: Map.update(acc.clients, client_id, [name], &[name | &1])}
        end
    end)
    |> then(fn acc ->
      %{
        realm: Enum.sort(acc.realm),
        clients: Map.new(acc.clients, fn {k, v} -> {k, Enum.sort(v)} end)
      }
    end)
  end

  defp composites_of(realm_id) do
    from(c in Composite, join: r in Role, on: r.id == c.role_id, where: r.realm_id == ^realm_id)
    |> select([c], {c.role_id, c.child_id})
    |> Repo.all()
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # Every role reached through composites; the visited set stops cycles.
  defp expand([], _composites, seen), do: Map.keys(seen)

  defp expand([id | rest], composites, seen) when is_map_key(seen, id),
    do: expand(rest, composites, seen)

  defp expand([id | rest], composites, seen),
    do: expand(Map.get(composites, id, []) ++ rest, composites, Map.put(seen, id, true))

  defp of_client(query, nil), do: where(query, [r], is_nil(r.oauth_client_id))
  defp of_client(query, client_id), do: where(query, [r], r.oauth_client_id == ^client_id)
end
