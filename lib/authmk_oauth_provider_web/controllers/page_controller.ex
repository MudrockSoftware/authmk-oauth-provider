defmodule AuthmkOAuthProviderWeb.PageController do
  @moduledoc """
  The server's front page: where admins and users go from here. Signed-in
  admins go straight to the admin console. Realm names aren't listed:
  users reach their realm's pages from its URL.
  """

  use AuthmkOAuthProviderWeb, :controller

  alias AuthmkOAuthProvider.{Admins, Realms}

  plug Authmk.Plug.FetchSession, auth: AuthmkOAuthProvider.Auth

  def home(conn, _params) do
    if Admins.allowed?(conn.assigns.current_user, conn.assigns.current_session) do
      redirect(conn, to: ~p"/admin")
    else
      render(conn, :home, has_master?: Realms.get_by_name(Realms.master()) != nil)
    end
  end
end
