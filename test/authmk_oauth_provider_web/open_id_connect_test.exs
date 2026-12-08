defmodule AuthmkOAuthProviderWeb.OpenIDConnectTest do
  # The OAuth provider at its compatible paths:
  # /realms/{realm}/protocol/openid-connect/* and the realm's discovery.
  use AuthmkOAuthProviderWeb.ConnCase, async: true

  import AuthmkOAuthProvider.RealmsFixtures

  alias Authmk.Plugins.OAuthProvider
  alias AuthmkOAuthProvider.Auth

  @base "http://localhost:4002"
  @origin @base
  @redirect_uri "https://app.test/callback"
  @verifier "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
  @challenge :sha256 |> :crypto.hash(@verifier) |> Base.url_encode64(padding: false)

  setup do
    acme = realm_fixture(name: "acme")
    globex = realm_fixture(name: "globex")

    {:ok, client} =
      OAuthProvider.create_client(
        Auth,
        %{
          "redirect_uris" => [@redirect_uri],
          "post_logout_redirect_uris" => [@redirect_uri],
          "grant_types" => ["authorization_code", "refresh_token"],
          "scope" => "openid email offline_access"
        },
        tenant: acme.id,
        skip_consent: true
      )

    %{acme: acme, globex: globex, client: client}
  end

  defp protocol(realm, path), do: "/realms/#{realm}/protocol/openid-connect/#{path}"

  defp basic(conn, client) do
    credentials = Base.encode64(client.client_id <> ":" <> client.client_secret)
    put_req_header(conn, "authorization", "Basic " <> credentials)
  end

  defp location(conn), do: conn |> get_resp_header("location") |> hd()

  # Signs a member in through the realm and runs the code flow on the
  # compatible paths. Returns the tokens and the signed-in conn.
  defp sign_in_tokens(conn, realm, client, user) do
    conn =
      conn
      |> put_req_header("origin", @origin)
      |> post("/realms/#{realm}/auth/sign-in/email", %{email: user.email, password: password()})
      |> recycle()

    redirect =
      conn
      |> get(protocol(realm, "auth"), %{
        response_type: "code",
        client_id: client.client_id,
        redirect_uri: @redirect_uri,
        scope: "openid email offline_access",
        state: "xyz",
        code_challenge: @challenge,
        code_challenge_method: "S256"
      })
      |> location()
      |> URI.parse()

    query = URI.decode_query(redirect.query)
    assert query["iss"] == "#{@base}/realms/#{realm}"

    tokens =
      build_conn()
      |> basic(client)
      |> post(protocol(realm, "token"), %{
        grant_type: "authorization_code",
        code: query["code"],
        redirect_uri: @redirect_uri,
        code_verifier: @verifier
      })
      |> json_response(200)

    {tokens, recycle(conn)}
  end

  defp tokens(conn, realm, client, user),
    do: conn |> sign_in_tokens(realm, client, user) |> elem(0)

  describe "discovery" do
    test "advertises the realm's issuer and compatible endpoints", %{conn: conn} do
      realm = "#{@base}/realms/acme"
      doc = conn |> get("/realms/acme/.well-known/openid-configuration") |> json_response(200)

      assert doc["issuer"] == realm
      assert doc["authorization_endpoint"] == realm <> "/protocol/openid-connect/auth"
      assert doc["token_endpoint"] == realm <> "/protocol/openid-connect/token"
      assert doc["introspection_endpoint"] == realm <> "/protocol/openid-connect/token/introspect"
      assert doc["userinfo_endpoint"] == realm <> "/protocol/openid-connect/userinfo"
      assert doc["end_session_endpoint"] == realm <> "/protocol/openid-connect/logout"
      assert doc["revocation_endpoint"] == realm <> "/protocol/openid-connect/revoke"
      assert doc["jwks_uri"] == realm <> "/protocol/openid-connect/certs"

      assert doc["pushed_authorization_request_endpoint"] ==
               realm <> "/protocol/openid-connect/ext/par/request"

      assert "RS256" in doc["id_token_signing_alg_values_supported"]
    end

    test "serves OAuth metadata at both places", %{conn: conn} do
      for path <- [
            "/realms/globex/.well-known/oauth-authorization-server",
            "/.well-known/oauth-authorization-server/realms/globex",
            "/.well-known/openid-configuration/realms/globex"
          ] do
        doc = conn |> get(path) |> json_response(200)
        assert doc["issuer"] == "#{@base}/realms/globex", path
        assert doc["token_endpoint"] == "#{@base}/realms/globex/protocol/openid-connect/token"
      end
    end

    test "a realm's frontend URL is its issuer", %{conn: conn, acme: acme} do
      {:ok, _acme} =
        AuthmkOAuthProvider.Realms.update(acme, %{frontend_url: "https://id.acme.test"})

      doc = conn |> get("/realms/acme/.well-known/openid-configuration") |> json_response(200)
      assert doc["issuer"] == "https://id.acme.test/realms/acme"
      assert doc["jwks_uri"] == "https://id.acme.test/realms/acme/protocol/openid-connect/certs"
    end

    test "unknown realms, documents, and endpoints are a 404", %{conn: conn, acme: acme} do
      assert json_response(get(conn, "/realms/initech/.well-known/openid-configuration"), 404)
      assert json_response(get(conn, "/.well-known/openid-configuration/realms/initech"), 404)
      assert json_response(get(conn, "/realms/acme/.well-known/security.txt"), 404)
      assert json_response(get(conn, protocol("acme", "nope")), 404)
      assert json_response(get(conn, protocol("acme", "token/nope")), 404)

      {:ok, _acme} = AuthmkOAuthProvider.Realms.update(acme, %{enabled: false})
      assert json_response(get(conn, "/realms/acme/.well-known/openid-configuration"), 404)
    end
  end

  describe "endpoints" do
    test "the code flow, userinfo, introspection, and revocation", %{
      conn: conn,
      acme: acme,
      client: client
    } do
      ada = user_fixture(%{email: "ada@example.com"}, [acme])
      tokens = tokens(conn, "acme", client, ada)

      keys = build_conn() |> get(protocol("acme", "certs")) |> json_response(200)
      %{"kid" => kid} = tokens["id_token"] |> JOSE.JWS.peek_protected() |> JSON.decode!()
      key = Enum.find(keys["keys"], &(&1["kid"] == kid))

      assert {true, %JOSE.JWT{fields: claims}, _jws} =
               JOSE.JWT.verify_strict(JOSE.JWK.from_map(key), ["RS256"], tokens["id_token"])

      assert claims["iss"] == "#{@base}/realms/acme"

      userinfo =
        build_conn()
        |> put_req_header("authorization", "Bearer " <> tokens["access_token"])
        |> get(protocol("acme", "userinfo"))
        |> json_response(200)

      assert userinfo["sub"] == ada.id
      assert userinfo["email"] == "ada@example.com"

      introspect = fn token ->
        build_conn()
        |> basic(client)
        |> post(protocol("acme", "token/introspect"), %{token: token})
        |> json_response(200)
      end

      assert %{"active" => true, "sub" => sub} = introspect.(tokens["access_token"])
      assert sub == ada.id

      refreshed =
        build_conn()
        |> basic(client)
        |> post(protocol("acme", "token"), %{
          grant_type: "refresh_token",
          refresh_token: tokens["refresh_token"]
        })
        |> json_response(200)

      assert build_conn()
             |> basic(client)
             |> post(protocol("acme", "revoke"), %{token: refreshed["refresh_token"]})
             |> response(200)

      assert introspect.(refreshed["access_token"]) == %{"active" => false}
    end

    test "a realm's tokens and clients are unknown in another realm", %{
      conn: conn,
      acme: acme,
      globex: globex,
      client: client
    } do
      ada = user_fixture(%{}, [acme, globex])
      tokens = tokens(conn, "acme", client, ada)

      assert build_conn()
             |> put_req_header("authorization", "Bearer " <> tokens["access_token"])
             |> get(protocol("globex", "userinfo"))
             |> response(401)

      assert build_conn()
             |> basic(client)
             |> post(protocol("globex", "token/introspect"), %{token: tokens["access_token"]})
             |> response(401)

      acme_keys = build_conn() |> get(protocol("acme", "certs")) |> json_response(200)
      globex_keys = build_conn() |> get(protocol("globex", "certs")) |> json_response(200)
      kids = &MapSet.new(&1["keys"], fn key -> key["kid"] end)
      assert MapSet.disjoint?(kids.(acme_keys), kids.(globex_keys))
    end

    test "logout signs the user out of the session the ID token names", %{
      conn: conn,
      acme: acme,
      client: client
    } do
      ada = user_fixture(%{}, [acme])
      {tokens, conn} = sign_in_tokens(conn, "acme", client, ada)

      conn =
        get(conn, protocol("acme", "logout"), %{
          id_token_hint: tokens["id_token"],
          post_logout_redirect_uri: @redirect_uri,
          state: "bye"
        })

      assert location(conn) == @redirect_uri <> "?state=bye"

      introspection =
        build_conn()
        |> basic(client)
        |> post(protocol("acme", "token/introspect"), %{token: tokens["refresh_token"]})
        |> json_response(200)

      assert introspection == %{"active" => false}
    end
  end
end
