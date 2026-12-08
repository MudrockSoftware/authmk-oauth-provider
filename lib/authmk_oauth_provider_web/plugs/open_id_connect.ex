defmodule AuthmkOAuthProviderWeb.Plugs.OpenIDConnect do
  @moduledoc """
  The OAuth provider at the paths relying parties already know, for the
  realm that `AuthmkOAuthProviderWeb.Plugs.Realm` put on the conn:

    * `/realms/{realm}/protocol/openid-connect/{endpoint}`: `auth`,
      `token`, `token/introspect`, `userinfo`, `logout`, `revoke`, `certs`,
      `ext/par/request` (`AuthmkOAuthProvider.Realms.Resolver.authmk_path/1`);
    * `/realms/{realm}/.well-known/openid-configuration` and
      `oauth-authorization-server`, and both at RFC 8414's place,
      `/.well-known/{document}/realms/{realm}`;
    * `/realms/{realm}/clients-registrations/openid-connect`: dynamic
      client registration (RFC 7591), when the realm takes registrations
      (`AuthmkOAuthProvider.Realms.OAuthSettings`).

  Each request is rewritten to authmk's path and handed to
  `AuthmkOAuthProvider.Auth` with the realm as tenant. Discovery advertises
  these URLs (the provider's `endpoint_url`). Other paths are a 404.
  """

  @behaviour Plug

  import Plug.Conn

  alias AuthmkOAuthProvider.Realms.Resolver

  @documents ["openid-configuration", "oauth-authorization-server"]

  @impl true
  def init(kind) when kind in [:protocol, :well_known, :registration], do: kind

  @impl true
  def call(%Plug.Conn{path_params: %{"realm" => realm, "path" => path}} = conn, :protocol) do
    case Resolver.authmk_path(path) do
      nil -> not_found(conn)
      authmk -> forward(conn, authmk, ["realms", realm, "protocol", "openid-connect"])
    end
  end

  def call(%Plug.Conn{path_params: %{"realm" => realm}} = conn, :registration),
    do: forward(conn, ["oauth2", "register"], ["realms", realm, "clients-registrations"])

  def call(%Plug.Conn{path_params: %{"realm" => realm, "document" => doc}} = conn, :well_known)
      when doc in @documents,
      do: forward(conn, [".well-known", doc], ["realms", realm])

  def call(conn, :well_known), do: not_found(conn)

  defp forward(conn, path_info, script_name) do
    %{conn | path_info: path_info, script_name: conn.script_name ++ script_name}
    |> AuthmkOAuthProvider.Auth.call([])
  end

  defp not_found(conn) do
    conn
    |> put_status(:not_found)
    |> Phoenix.Controller.json(%{error: "not_found", error_description: "Unknown endpoint"})
    |> halt()
  end
end
