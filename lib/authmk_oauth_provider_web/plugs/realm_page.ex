defmodule AuthmkOAuthProviderWeb.Plugs.RealmPage do
  @moduledoc """
  Assigns for a realm's own pages (sign-in and account): the realm, its
  login settings, branding, display name, and the path of authmk within
  it. Gives the browser its id for login alerts
  (`AuthmkOAuthProvider.LoginAlerts`). These pages hold signed requests and credentials: never cached,
  never framed.
  """

  @behaviour Plug

  import Plug.Conn

  alias AuthmkOAuthProvider.Realms
  alias AuthmkOAuthProvider.Realms.{Realm, Resolver}

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    %Realm{} = realm = Resolver.realm(conn)

    conn
    |> assign(:realm, realm)
    |> assign(:login_settings, Realms.login_settings(realm))
    |> assign(:branding, Realms.branding(realm))
    |> assign(:realm_name, realm.display_name || realm.name)
    |> assign(:auth_path, "/realms/#{realm.name}/auth")
    |> AuthmkOAuthProvider.LoginAlerts.put_browser_id()
    |> put_resp_header("cache-control", "no-store")
    |> put_resp_header("content-security-policy", "frame-ancestors 'none'")
  end
end
