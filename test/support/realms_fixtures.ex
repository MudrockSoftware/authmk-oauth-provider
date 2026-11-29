defmodule AuthmkOAuthProvider.RealmsFixtures do
  @moduledoc "Realms, users, and members for tests."

  alias AuthmkOAuthProvider.{Auth, Realms}
  alias AuthmkOAuthProvider.Realms.Members

  @password "correct horse battery"

  @doc "The password `user_fixture/1` gives users."
  def password, do: @password

  @doc "A new realm named `name` (default: a unique one)."
  def realm_fixture(attrs \\ %{}) do
    attrs = Map.new(attrs)
    name = Map.get(attrs, :name, "realm-#{System.unique_integer([:positive])}")
    {:ok, realm} = Realms.create(Map.put(attrs, :name, name))
    realm
  end

  @doc "A user with a verified email and `password/0`, in `realms`."
  def user_fixture(attrs \\ %{}, realms \\ []) do
    user = Authmk.Testing.create_user(Auth, Map.merge(%{password: @password}, Map.new(attrs)))
    for realm <- realms, do: {:ok, _member} = Members.add(realm, user.id)
    user
  end
end
