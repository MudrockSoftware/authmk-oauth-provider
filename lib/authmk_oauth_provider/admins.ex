defmodule AuthmkOAuthProvider.Admins do
  @moduledoc """
  Who may use the admin console: enabled members of the `master` realm
  with the organization role `owner` or `admin` (`authmk_oauth_providerctl
  admin create` makes them), signed in through the master realm.
  """

  alias AuthmkOAuthProvider.Realms
  alias AuthmkOAuthProvider.Realms.{Members, Realm, Sessions}

  @roles ~w(owner admin)

  @doc "Whether the user is an admin, whatever their session."
  @spec admin?(map() | nil) :: boolean()
  def admin?(%{id: user_id}) do
    case Realms.get_by_name(Realms.master()) do
      %Realm{} = master ->
        match?(%{enabled: true, role: role} when role in @roles, Members.get(master, user_id))

      nil ->
        false
    end
  end

  def admin?(_user), do: false

  @doc """
  Whether this user and session may use the admin console now: an admin,
  with a live sign-in through the master realm.
  """
  @spec allowed?(map() | nil, map() | nil) :: boolean()
  def allowed?(%{} = user, %{} = session) do
    with %Realm{} = master <- Realms.get_by_name(Realms.master()),
         %{} <- Sessions.current(master, session) do
      admin?(user)
    else
      _none -> false
    end
  end

  def allowed?(_user, _session), do: false
end
