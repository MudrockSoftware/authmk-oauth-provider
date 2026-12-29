defmodule AuthmkOAuthProvider.Groups do
  @moduledoc """
  A realm's groups: a tree of groups, their members, and their roles.
  Members hold the roles of their groups and of the groups those are in.
  """

  import Ecto.Query

  alias AuthmkOAuthProvider.Groups.{Group, GroupRole, Member}
  alias AuthmkOAuthProvider.Realms.Realm
  alias AuthmkOAuthProvider.Repo
  alias AuthmkOAuthProvider.Roles.Role

  @doc "Every group of the realm, by name (`parent_id` makes the tree)."
  @spec list(Realm.t()) :: [Group.t()]
  def list(%Realm{id: realm_id}),
    do: Repo.all(from(g in Group, where: g.realm_id == ^realm_id, order_by: g.name))

  @doc "A group of the realm by id, or `nil`."
  @spec get(Realm.t(), String.t()) :: Group.t() | nil
  def get(%Realm{id: realm_id}, id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> Repo.get_by(Group, id: id, realm_id: realm_id)
      :error -> nil
    end
  end

  @doc "A group's path, like `/staff/engineering`."
  @spec path(Group.t(), [Group.t()]) :: String.t()
  def path(%Group{} = group, groups) do
    by_id = Map.new(groups, &{&1.id, &1})
    group |> ancestors(by_id, []) |> Enum.map_join(&("/" <> &1.name))
  end

  defp ancestors(nil, _by_id, acc), do: acc

  defp ancestors(%Group{parent_id: parent} = group, by_id, acc),
    do: ancestors(parent && by_id[parent], by_id, [group | acc])

  @doc "Makes a group, at the top or inside `parent`."
  @spec create(Realm.t(), map(), Group.t() | nil) ::
          {:ok, Group.t()} | {:error, Ecto.Changeset.t()}
  def create(%Realm{id: realm_id}, attrs, parent \\ nil) do
    %Group{realm_id: realm_id, parent_id: parent && parent.id}
    |> Group.changeset(attrs)
    |> name_free()
    |> Repo.insert()
  end

  @doc "Renames a group, or changes its default flag."
  @spec update(Group.t(), map()) :: {:ok, Group.t()} | {:error, Ecto.Changeset.t()}
  def update(%Group{} = group, attrs),
    do: group |> Group.changeset(attrs) |> name_free() |> Repo.update()

  @doc "Deletes a group, with the groups inside it."
  @spec delete(Group.t()) :: {:ok, Group.t()} | {:error, Ecto.Changeset.t()}
  def delete(%Group{} = group), do: Repo.delete(group)

  # The unique index sees top-level groups (no parent) as all different.
  defp name_free(changeset) do
    %Group{realm_id: realm_id, id: id} = changeset.data
    parent = Ecto.Changeset.get_field(changeset, :parent_id)
    name = Ecto.Changeset.get_field(changeset, :name)

    query = from(g in Group, where: g.realm_id == ^realm_id and g.name == ^(name || ""))

    query =
      if parent,
        do: where(query, [g], g.parent_id == ^parent),
        else: where(query, [g], is_nil(g.parent_id))

    query = if id, do: where(query, [g], g.id != ^id), else: query

    if changeset.valid? and Repo.exists?(query),
      do: Ecto.Changeset.add_error(changeset, :name, "has already been taken"),
      else: changeset
  end

  @doc "The members of a group (user ids)."
  @spec member_ids(Group.t()) :: [String.t()]
  def member_ids(%Group{id: id}),
    do: Repo.all(from(m in Member, where: m.group_id == ^id, select: m.user_id))

  @doc "The realm's groups a user is in, by name."
  @spec user_groups(Realm.t(), String.t()) :: [Group.t()]
  def user_groups(%Realm{id: realm_id}, user_id) do
    Repo.all(
      from(g in Group,
        join: m in Member,
        on: m.group_id == g.id,
        where: m.user_id == ^user_id and g.realm_id == ^realm_id,
        order_by: g.name
      )
    )
  end

  @doc "The ids of a user's groups and of every group those are inside."
  @spec ids_with_ancestors(Realm.t(), String.t()) :: [String.t()]
  def ids_with_ancestors(%Realm{} = realm, user_id) do
    case user_groups(realm, user_id) do
      [] ->
        []

      groups ->
        by_id = Map.new(list(realm), &{&1.id, &1})
        groups |> Enum.flat_map(&ancestors(&1, by_id, [])) |> Enum.map(& &1.id) |> Enum.uniq()
    end
  end

  @doc "Puts a user in a group."
  @spec join(Group.t(), String.t()) :: :ok
  def join(%Group{id: id}, user_id) do
    now = DateTime.utc_now(:second)

    Repo.insert_all(Member, [%{group_id: id, user_id: user_id, inserted_at: now}],
      on_conflict: :nothing
    )

    :ok
  end

  @doc "Takes a user out of a group."
  @spec leave(Group.t(), String.t()) :: :ok
  def leave(%Group{id: id}, user_id) do
    Repo.delete_all(from(m in Member, where: m.group_id == ^id and m.user_id == ^user_id))
    :ok
  end

  @doc "Puts a new member of the realm in its default groups."
  @spec join_defaults(Realm.t(), String.t()) :: :ok
  def join_defaults(%Realm{id: realm_id}, user_id) do
    from(g in Group, where: g.realm_id == ^realm_id and g.default)
    |> Repo.all()
    |> Enum.each(&join(&1, user_id))
  end

  @doc "Takes a user out of every group of the realm (they left it)."
  @spec remove_user(Realm.t(), String.t()) :: :ok
  def remove_user(%Realm{id: realm_id}, user_id) do
    groups = from(g in Group, where: g.realm_id == ^realm_id, select: g.id)

    Repo.delete_all(
      from(m in Member, where: m.user_id == ^user_id and m.group_id in subquery(groups))
    )

    :ok
  end

  @doc "The roles a group gives its members directly, by name."
  @spec roles(Group.t()) :: [Role.t()]
  def roles(%Group{id: id}) do
    Repo.all(
      from(r in Role,
        join: g in GroupRole,
        on: g.role_id == r.id,
        where: g.group_id == ^id,
        order_by: r.name
      )
    )
  end

  @doc "Gives a group's members a role of the same realm."
  @spec grant(Group.t(), Role.t()) :: :ok | {:error, :invalid}
  def grant(%Group{realm_id: realm, id: id}, %Role{realm_id: realm, id: role_id}) do
    Repo.insert_all(GroupRole, [%{group_id: id, role_id: role_id}], on_conflict: :nothing)
    :ok
  end

  def grant(_group, _role), do: {:error, :invalid}

  @doc "Stops a group giving a role."
  @spec revoke(Group.t(), Role.t()) :: :ok
  def revoke(%Group{id: id}, %Role{id: role_id}) do
    Repo.delete_all(from(g in GroupRole, where: g.group_id == ^id and g.role_id == ^role_id))
    :ok
  end
end
