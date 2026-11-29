defmodule AuthmkOAuthProviderWeb.Plugs.Realm do
  @moduledoc """
  Finds the realm named in the path (`/realms/{realm}/...`) and puts it on
  the conn for authmk's `tenant` (`AuthmkOAuthProvider.Realms.Resolver`).
  Unknown and disabled realms are a 404.
  """

  @behaviour Plug

  import Plug.Conn

  alias AuthmkOAuthProvider.Realms
  alias AuthmkOAuthProvider.Realms.{Realm, Resolver}

  @impl true
  def init(opts), do: opts

  @impl true
  def call(%Plug.Conn{path_params: %{"realm" => name}} = conn, _opts) do
    case Realms.get_by_name(name) do
      %Realm{enabled: true} = realm -> Resolver.put_realm(conn, realm)
      _missing_or_disabled -> not_found(conn)
    end
  end

  defp not_found(conn) do
    conn
    |> put_status(:not_found)
    |> Phoenix.Controller.json(%{
      error: "realm_not_found",
      error_description: "Realm does not exist"
    })
    |> halt()
  end
end
