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

  @doc """
  authmk's `endpoint_base_url`: the realm's authmk
  (`/realms/{realm}/auth`), so links authmk builds (in emails, to error
  pages) run with the realm as their tenant. Outside a realm, `/auth`.
  """
  @spec endpoint_base_url(Authmk.Context.t()) :: String.t()
  def endpoint_base_url(ctx) do
    case context_realm(ctx) do
      %Realm{} = realm -> realm_url(realm) <> "/auth"
      nil -> AuthmkOAuthProvider.Config.get().server.public_url <> "/auth"
    end
  end

  @doc "The Passkey plugin's `origin`: the realm's public URL's origin."
  @spec passkey_origin(Authmk.Context.t()) :: String.t() | nil
  def passkey_origin(ctx) do
    with %URI{} = uri <- realm_uri(ctx), do: URI.to_string(%URI{uri | path: nil, query: nil})
  end

  @doc "The Passkey plugin's `rp_id`: the realm's public host."
  @spec passkey_rp_id(Authmk.Context.t()) :: String.t() | nil
  def passkey_rp_id(ctx) do
    with %URI{host: host} <- realm_uri(ctx), do: host
  end

  @doc "The Passkey plugin's `rp_name`: the realm's name, as authenticators show it."
  @spec passkey_rp_name(Authmk.Context.t()) :: String.t() | nil
  def passkey_rp_name(ctx) do
    with %Realm{} = realm <- context_realm(ctx), do: realm.display_name || realm.name
  end

  # Outside a realm: nil, for the plugin's defaults.
  defp realm_uri(ctx) do
    with %Realm{} = realm <- context_realm(ctx), do: URI.parse(base_url(realm))
  end

  @doc "The OAuth provider's `issuer`: the realm's URL."
  @spec issuer(Authmk.Context.t()) :: String.t()
  def issuer(ctx) do
    case context_realm(ctx) do
      %Realm{} = realm -> realm_url(realm)
      nil -> AuthmkOAuthProvider.Config.get().server.public_url <> "/auth"
    end
  end

  # The provider's endpoints at their compatible paths, under
  # `/realms/{realm}/protocol/openid-connect/`: authmk's name for each, its
  # path there, and its path in authmk.
  @endpoints [
    {:oauth2_authorize, ["auth"], ["oauth2", "authorize"]},
    {:oauth2_token, ["token"], ["oauth2", "token"]},
    {:oauth2_introspect, ["token", "introspect"], ["oauth2", "introspect"]},
    {:oauth2_userinfo, ["userinfo"], ["oauth2", "userinfo"]},
    {:oauth2_end_session, ["logout"], ["oauth2", "end-session"]},
    {:oauth2_revoke, ["revoke"], ["oauth2", "revoke"]},
    {:oauth2_par, ["ext", "par", "request"], ["oauth2", "par"]},
    {:jwks, ["certs"], ["jwks"]}
  ]

  @protocol_path "/protocol/openid-connect"

  # Dynamic client registration (RFC 7591), at its compatible path.
  @registration_path "/clients-registrations/openid-connect"

  @doc """
  The OAuth provider's `endpoint_url`: the compatible URL of one of its
  endpoints in the context's realm, or `nil` to keep authmk's.
  """
  @spec endpoint_url(atom(), Authmk.Context.t()) :: String.t() | nil
  def endpoint_url(:oauth2_register, ctx) do
    case context_realm(ctx) do
      %Realm{} = realm -> realm_url(realm) <> @registration_path
      nil -> nil
    end
  end

  def endpoint_url(name, ctx) do
    with {^name, path, _authmk} <- List.keyfind(@endpoints, name, 0),
         %Realm{} = realm <- context_realm(ctx) do
      Enum.join([realm_url(realm) <> @protocol_path | path], "/")
    else
      _other -> nil
    end
  end

  @doc """
  authmk's path for a path under `/realms/{realm}/protocol/openid-connect/`
  (as segments), or `nil` for one that isn't served there.
  """
  @spec authmk_path([String.t()]) :: [String.t()] | nil
  def authmk_path(path) do
    case List.keyfind(@endpoints, path, 1) do
      {_name, ^path, authmk} -> authmk
      nil -> nil
    end
  end

  @doc """
  The OAuth provider's `metadata`: the discovery document with the claims
  this server adds (`AuthmkOAuthProvider.Claims`), and without the
  registration endpoint in realms that don't take registrations. The
  document names its realm only through its issuer.
  """
  @spec metadata(map()) :: map()
  def metadata(%{issuer: issuer} = document) do
    document =
      case document do
        %{claims_supported: claims} ->
          extra = AuthmkOAuthProvider.Claims.supported() ++ ["preferred_username", "typ"]
          %{document | claims_supported: Enum.uniq(claims ++ extra)}

        document ->
          document
      end

    if registration?(issuer), do: document, else: Map.delete(document, :registration_endpoint)
  end

  defp registration?(issuer) do
    with [_base, name] <- String.split(issuer, "/realms/", parts: 2),
         %Realm{} = realm <- Realms.get_by_name(name) do
      Realms.oauth_settings(realm).client_registration != :off
    else
      _other -> false
    end
  end

  @doc "The OAuth provider's `login_page`: the realm's sign-in page."
  @spec login_page(Authmk.Context.t()) :: String.t()
  def login_page(ctx), do: page(ctx, "/login")

  @doc "The OAuth provider's `logout_page`: the realm's sign-out confirmation."
  @spec logout_page(Authmk.Context.t()) :: String.t()
  def logout_page(ctx), do: page(ctx, "/logout")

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
