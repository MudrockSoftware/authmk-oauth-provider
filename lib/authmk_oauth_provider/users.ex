defmodule AuthmkOAuthProvider.Users do
  @moduledoc """
  A realm's users, for the admin console: members with their accounts,
  and making new ones.

  Users are server-wide (one account per email address); a realm holds
  memberships. Adding someone whose address already has an account makes
  that account a member.
  """

  import Ecto.Query

  alias Authmk.Store
  alias AuthmkOAuthProvider.{Auth, Realms, Repo}
  alias AuthmkOAuthProvider.Realms.{Members, Passwords, Realm}

  @limit 100

  @type entry :: %{user: struct(), member: struct()}

  @doc """
  The realm's members, by email, at most #{@limit}. `search` keeps those
  whose email, name, or username contains it.
  """
  @spec list(Realm.t(), String.t()) :: [entry()]
  def list(%Realm{id: realm_id}, search \\ "") do
    ctx = Realms.ctx()

    from(u in Store.module(ctx, :user),
      join: m in ^Store.module(ctx, :member),
      on: m.user_id == u.id,
      where: m.organization_id == ^realm_id,
      order_by: u.email,
      limit: @limit,
      select: %{user: u, member: m}
    )
    |> search(String.trim(search))
    |> Repo.all()
  end

  defp search(query, ""), do: query

  defp search(query, text) do
    pattern = "%" <> String.replace(String.downcase(text), ~w(\\ % _), &("\\" <> &1)) <> "%"

    where(
      query,
      [u],
      like(fragment("lower(?)", u.email), ^pattern) or
        like(fragment("lower(?)", u.name), ^pattern) or
        like(fragment("lower(?)", u.username), ^pattern)
    )
  end

  @doc "A member of the realm with their account, or `nil`."
  @spec get(Realm.t(), String.t()) :: entry() | nil
  def get(%Realm{} = realm, user_id) do
    with {:ok, user_id} <- Ecto.UUID.cast(user_id),
         %{} = member <- Members.get(realm, user_id),
         %{} = user <- Store.get_by(Realms.ctx(), :user, id: user_id) do
      %{user: user, member: member}
    else
      _none -> nil
    end
  end

  @doc """
  Adds a user to the realm by email: a new account (with `password`,
  checked against the realm's policy, or none), or the existing account of
  that address. `{:ok, user, :created | :added}`.
  """
  @spec add(Realm.t(), map()) ::
          {:ok, struct(), :created | :added} | {:error, Authmk.Error.t() | :already_member}
  def add(%Realm{} = realm, attrs) do
    email = Authmk.Email.normalize(to_string(attrs["email"] || ""))

    case Store.get_by(Realms.ctx(), :user, email: email) do
      nil -> create(realm, email, attrs)
      user -> join(realm, user)
    end
  end

  defp create(realm, email, attrs) do
    password = blank_to_nil(attrs["password"])
    name = blank_to_nil(attrs["name"])

    with :ok <- check_password(realm, password, email),
         {:ok, user} <-
           Authmk.Import.user(
             Auth,
             reject_nil(%{
               email: email,
               name: name,
               password: password,
               email_verified: attrs["email_verified"] in [true, "true"]
             })
           ),
         {:ok, _member} <- Members.add(realm, user.id) do
      {:ok, user, :created}
    end
  end

  defp join(realm, user) do
    case Members.get(realm, user.id) do
      nil -> with {:ok, _member} <- Members.add(realm, user.id), do: {:ok, user, :added}
      _member -> {:error, :already_member}
    end
  end

  defp check_password(_realm, nil, _email), do: :ok

  defp check_password(realm, password, email),
    do: Passwords.check(realm, nil, password, %{email: email})

  defp blank_to_nil(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      _value -> value
    end
  end

  defp blank_to_nil(_value), do: nil

  defp reject_nil(map), do: Map.reject(map, fn {_key, value} -> is_nil(value) end)
end
