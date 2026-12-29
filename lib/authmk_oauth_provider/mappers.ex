defmodule AuthmkOAuthProvider.Mappers do
  @moduledoc """
  A realm's claim mappers (`AuthmkOAuthProvider.Mappers.Mapper`): the
  realm's, for every client, and each client's own. `claims/5` works out
  what they add to a token; `AuthmkOAuthProvider.Claims` merges it in.
  """

  import Ecto.Query

  alias AuthmkOAuthProvider.Clients.Client
  alias AuthmkOAuthProvider.{Groups, Repo}
  alias AuthmkOAuthProvider.Mappers.Mapper
  alias AuthmkOAuthProvider.Realms.{Profile, Realm}

  # User fields a user attribute mapper can read, beside profile attributes.
  @user_fields %{
    "email" => :email,
    "email_verified" => :email_verified,
    "name" => :name,
    "username" => :username
  }

  @doc "The realm's mappers, or a client's with `client`, by name."
  @spec list(Realm.t(), Client.t() | nil) :: [Mapper.t()]
  def list(%Realm{id: realm_id}, client \\ nil) do
    Mapper
    |> where([m], m.realm_id == ^realm_id)
    |> of_client(client && client.id)
    |> order_by([m], m.name)
    |> Repo.all()
  end

  @doc "A mapper of the realm by id, or `nil`."
  @spec get(Realm.t(), String.t()) :: Mapper.t() | nil
  def get(%Realm{id: realm_id}, id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> Repo.get_by(Mapper, id: id, realm_id: realm_id)
      :error -> nil
    end
  end

  @doc "Makes a mapper for the realm, or for `client`."
  @spec create(Realm.t(), map(), Client.t() | nil) ::
          {:ok, Mapper.t()} | {:error, Ecto.Changeset.t()}
  def create(%Realm{id: realm_id}, attrs, client \\ nil) do
    changeset =
      Mapper.changeset(%Mapper{realm_id: realm_id, oauth_client_id: client && client.id}, attrs)

    with {:ok, changeset} <- name_free(changeset), do: Repo.insert(changeset)
  end

  @doc "Deletes a mapper."
  @spec delete(Mapper.t()) :: {:ok, Mapper.t()} | {:error, Ecto.Changeset.t()}
  def delete(%Mapper{} = mapper), do: Repo.delete(mapper)

  # Unique indexes see an empty client as different from every other, so
  # realm mappers are checked here.
  defp name_free(%Ecto.Changeset{valid?: false} = changeset), do: {:error, changeset}

  defp name_free(%Ecto.Changeset{data: mapper} = changeset) do
    name = Ecto.Changeset.get_field(changeset, :name)

    taken? =
      Mapper
      |> where([m], m.realm_id == ^mapper.realm_id and m.name == ^name)
      |> of_client(mapper.oauth_client_id)
      |> Repo.exists?()

    if taken?,
      do: {:error, Ecto.Changeset.add_error(changeset, :name, "has already been taken")},
      else: {:ok, changeset}
  end

  defp of_client(query, nil), do: where(query, [m], is_nil(m.oauth_client_id))
  defp of_client(query, client_id), do: where(query, [m], m.oauth_client_id == ^client_id)

  @doc """
  The claims the mappers of the realm and of `client` (authmk's client
  record) add to a token for `user` (`nil` for a client's own token),
  with `scopes` granted. `target` is `:id_token` (ID tokens and user info)
  or `:access_token`.
  """
  @spec claims(Realm.t(), map(), map() | nil, [String.t()], :id_token | :access_token) :: map()
  def claims(%Realm{} = realm, client, user, scopes, target) do
    realm
    |> applying(client.id, scopes, target)
    |> Enum.reduce({%{}, %{}}, fn mapper, {claims, cache} ->
      {value, cache} = value(mapper, realm, user, cache)
      {put(claims, mapper, value, client), cache}
    end)
    |> elem(0)
  end

  defp applying(realm, client_id, scopes, target) do
    from(m in Mapper,
      where: m.realm_id == ^realm.id,
      where: is_nil(m.oauth_client_id) or m.oauth_client_id == ^client_id,
      where: field(m, ^target) == true,
      # The client's own come last, so they win.
      order_by: [asc: not is_nil(m.oauth_client_id), asc: m.name]
    )
    |> Repo.all()
    |> Enum.filter(&(is_nil(&1.scope) or &1.scope in scopes))
  end

  defp value(%Mapper{kind: :hardcoded, value: value}, _realm, _user, cache), do: {value, cache}
  defp value(%Mapper{kind: :audience, value: value}, _realm, _user, cache), do: {value, cache}
  defp value(_mapper, _realm, nil, cache), do: {nil, cache}

  defp value(%Mapper{kind: :user_attribute} = mapper, realm, user, cache) do
    {values, cache} =
      case Map.fetch(@user_fields, mapper.attribute) do
        {:ok, key} ->
          {List.wrap(Map.get(user, key)), cache}

        :error ->
          {profile, cache} = cached(cache, :profile, fn -> Profile.values(realm, user.id) end)
          {Map.get(profile, mapper.attribute, []), cache}
      end

    {if(mapper.multivalued, do: values, else: List.first(values)), cache}
  end

  defp value(%Mapper{kind: :group_membership} = mapper, realm, user, cache) do
    {groups, cache} = cached(cache, :groups, fn -> Groups.user_groups(realm, user.id) end)

    if mapper.full_path do
      {all, cache} = cached(cache, :all_groups, fn -> Groups.list(realm) end)
      {Enum.map(groups, &Groups.path(&1, all)), cache}
    else
      {Enum.map(groups, & &1.name), cache}
    end
  end

  defp cached(cache, key, fun) do
    case Map.fetch(cache, key) do
      {:ok, value} ->
        {value, cache}

      :error ->
        value = fun.()
        {value, Map.put(cache, key, value)}
    end
  end

  defp put(claims, _mapper, nil, _client), do: claims

  defp put(claims, %Mapper{kind: :audience}, audience, client) do
    Map.update(claims, "aud", [client.client_id, audience], &Enum.uniq(&1 ++ [audience]))
  end

  defp put(claims, %Mapper{claim: claim}, value, _client),
    do: deep_put(claims, String.split(claim, "."), value)

  defp deep_put(map, [key], value), do: Map.put(map, key, value)

  defp deep_put(map, [key | rest], value) do
    inner =
      case Map.get(map, key) do
        %{} = inner -> inner
        _other -> %{}
      end

    Map.put(map, key, deep_put(inner, rest, value))
  end

  @doc "`claims` with `more` merged in, nested maps merged too; `more` wins."
  @spec merge(map(), map()) :: map()
  def merge(claims, more) do
    Map.merge(claims, more, fn
      _key, %{} = left, %{} = right -> merge(left, right)
      _key, _left, right -> right
    end)
  end
end
