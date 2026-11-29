defmodule AuthmkOAuthProvider.Realms.Resolver do
  @moduledoc """
  The realm of a request, and the realm-specific URLs authmk asks for.

  `AuthmkOAuthProviderWeb.Plugs.Realm` finds the realm named in the path
  (`/realms/{realm}/...`) and puts it on the conn; `tenant/1` hands its id
  to authmk, which passes it back on `Authmk.Context` as `tenant`.
  """

  alias AuthmkOAuthProvider.Realms
  alias AuthmkOAuthProvider.Realms.Realm

  @private :authmk_oauth_provider_realm

  @doc "Puts the request's realm on the conn."
  @spec put_realm(Plug.Conn.t(), Realm.t()) :: Plug.Conn.t()
  def put_realm(conn, %Realm{} = realm), do: Plug.Conn.put_private(conn, @private, realm)

  @doc "The request's realm, or `nil`."
  @spec realm(Plug.Conn.t() | nil) :: Realm.t() | nil
  def realm(%Plug.Conn{private: private}), do: private[@private]
  def realm(nil), do: nil

  @doc "authmk's `tenant` option: the id of the request's realm, or `nil`."
  @spec tenant(Plug.Conn.t()) :: String.t() | nil
  def tenant(conn) do
    case realm(conn) do
      %Realm{id: id} -> id
      nil -> nil
    end
  end

  @doc """
  The realm of an authmk context: the one on its request, or the one its
  tenant names (for work done without a request, like back-channel
  logout).
  """
  @spec context_realm(Authmk.Context.t()) :: Realm.t() | nil
  def context_realm(%{tenant: nil}), do: nil

  def context_realm(%{tenant: tenant, conn: conn}) do
    case realm(conn) do
      %Realm{id: ^tenant} = realm -> realm
      _other -> Realms.get(tenant)
    end
  end

  @doc """
  authmk's branding for a context's pages and emails: the realm's display
  name. `nil` outside a realm, for authmk's defaults.
  """
  @spec branding(Authmk.Context.t()) :: %{app_name: String.t()} | nil
  def branding(ctx) do
    case context_realm(ctx) do
      %Realm{} = realm -> %{app_name: realm.display_name || realm.name}
      nil -> nil
    end
  end

  @doc "The realm's public URL: its frontend URL, or the server's public URL."
  @spec base_url(Realm.t()) :: String.t()
  def base_url(%Realm{frontend_url: url}) when is_binary(url), do: url
  def base_url(%Realm{}), do: AuthmkOAuthProvider.Config.get().server.public_url

  @doc "The realm's URL: `https://host/realms/{name}`."
  @spec realm_url(Realm.t()) :: String.t()
  def realm_url(%Realm{name: name} = realm), do: base_url(realm) <> "/realms/" <> name

  @doc "The OAuth provider's `issuer`: the realm's URL."
  @spec issuer(Authmk.Context.t()) :: String.t()
  def issuer(ctx) do
    case context_realm(ctx) do
      %Realm{} = realm -> realm_url(realm)
      nil -> AuthmkOAuthProvider.Config.get().server.public_url <> "/auth"
    end
  end

  @doc "The OAuth provider's `login_page`: the realm's sign-in page."
  @spec login_page(Authmk.Context.t()) :: String.t()
  def login_page(ctx), do: page(ctx, "/login")

  @doc "The OAuth provider's `consent_page`: the realm's consent page."
  @spec consent_page(Authmk.Context.t()) :: String.t()
  def consent_page(ctx), do: page(ctx, "/consent")

  defp page(ctx, path) do
    case context_realm(ctx) do
      %Realm{} = realm -> realm_url(realm) <> path
      # authmk only shows pages for requests in a realm.
      nil -> "/"
    end
  end
end
