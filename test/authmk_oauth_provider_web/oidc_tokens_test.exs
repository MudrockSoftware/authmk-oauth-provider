defmodule AuthmkOAuthProviderWeb.OIDCTokensTest do
  # Tokens for clients managed through AuthmkOAuthProvider.Clients: their
  # settings, the realm's, and the compatible claim shape.
  use AuthmkOAuthProviderWeb.ConnCase, async: true

  import AuthmkOAuthProvider.RealmsFixtures
  import AuthmkOAuthProviderWeb.OIDCHelpers

  alias AuthmkOAuthProvider.{Clients, Realms}
  alias AuthmkOAuthProvider.Realms.Profile

  @redirect "https://app.test/callback"

  setup do
    realm = realm_fixture(name: "acme")

    ada =
      user_fixture(%{email: "ada@example.com", username: "ada", name: "Ada Lovelace"}, [realm])

    {:ok, client} =
      Clients.create(realm, %{
        client_id: "grafana-web",
        redirect_uris: [@redirect],
        web_origins: ["+", "https://extra.test"]
      })

    %{realm: realm, ada: ada, client: client}
  end

  test "access tokens have the compatible claims and the realm's lifetime", %{
    conn: conn,
    ada: ada,
    client: client
  } do
    conn = sign_in(conn, "acme", ada.email)

    tokens =
      tokens(conn, "acme", client, @redirect, scope: "openid profile email web-origins")

    assert tokens["expires_in"] == 300

    access = claims(tokens["access_token"])
    assert header(tokens["access_token"])["typ"] == "at+jwt"
    assert access["typ"] == "Bearer"
    assert access["iss"] == base_url() <> "/realms/acme"
    assert access["sub"] == ada.id
    assert access["preferred_username"] == "ada"
    assert access["email"] == "ada@example.com"
    assert access["email_verified"] == true
    assert access["name"] == "Ada Lovelace"
    assert access["allowed-origins"] == ["https://app.test", "https://extra.test"]
    assert access["exp"] - access["iat"] == 300
    assert access["scope"] == "openid profile email web-origins"

    id = claims(tokens["id_token"])
    assert id["azp"] == "grafana-web"
    assert id["preferred_username"] == "ada"
    refute Map.has_key?(id, "allowed-origins")
  end

  test "a client's own lifetimes and signing algorithm", %{conn: conn, ada: ada, client: client} do
    {:ok, client} =
      Clients.update(client, %{access_token_lifespan: 120, signing_algorithm: "ES256"})

    client = %{client | secret: Clients.rotate_secret(client) |> elem(1) |> Map.get(:secret)}
    tokens = conn |> sign_in("acme", ada.email) |> tokens("acme", client, @redirect)

    assert tokens["expires_in"] == 120
    assert header(tokens["id_token"])["alg"] == "ES256"
    assert header(tokens["access_token"])["alg"] == "ES256"
  end

  test "profile attributes become standard claims", %{
    conn: conn,
    realm: realm,
    ada: ada,
    client: client
  } do
    for name <- ~w(given_name family_name phone_number street locality postal_code country),
        do: {:ok, _attribute} = Profile.create_attribute(realm, %{name: name})

    {:ok, _values} =
      Profile.put(realm, ada.id, :admin, %{
        "given_name" => "Ada",
        "family_name" => "Lovelace",
        "phone_number" => "+44 20 7946 0000",
        "street" => "12 St James's Square",
        "locality" => "London",
        "postal_code" => "SW1Y 4JH",
        "country" => "GB"
      })

    tokens =
      conn
      |> sign_in("acme", ada.email)
      |> tokens("acme", client, @redirect, scope: "openid profile phone address")

    userinfo =
      build_conn()
      |> put_req_header("authorization", "Bearer " <> tokens["access_token"])
      |> get(protocol("acme", "userinfo"))
      |> json_response(200)

    assert userinfo["given_name"] == "Ada"
    assert userinfo["family_name"] == "Lovelace"
    assert userinfo["phone_number"] == "+44 20 7946 0000"

    assert userinfo["address"] == %{
             "street_address" => "12 St James's Square",
             "locality" => "London",
             "postal_code" => "SW1Y 4JH",
             "country" => "GB"
           }

    refute Map.has_key?(userinfo, "email")
    assert claims(tokens["id_token"])["given_name"] == "Ada"
  end

  describe "client credentials" do
    test "need service accounts", %{realm: realm, client: client} do
      request = fn client ->
        build_conn()
        |> basic(client.client_id, client.secret)
        |> post(protocol("acme", "token"), %{grant_type: "client_credentials"})
      end

      assert json_response(request.(client), 400)["error"] == "unauthorized_client"

      {:ok, service} =
        Clients.create(realm, %{
          client_id: "reporting-job",
          standard_flow: false,
          service_accounts: true
        })

      tokens = json_response(request.(service), 200)
      access = claims(tokens["access_token"])
      assert access["preferred_username"] == "service-account-reporting-job"
      assert access["sub"] == "reporting-job"
      refute Map.has_key?(tokens, "refresh_token")
    end

    test "bearer-only clients get no tokens but may introspect", %{
      conn: conn,
      realm: realm,
      ada: ada,
      client: client
    } do
      {:ok, api} = Clients.create(realm, %{client_id: "orders-api", kind: "bearer_only"})

      refused =
        build_conn()
        |> basic(api.client_id, api.secret)
        |> post(protocol("acme", "token"), %{grant_type: "client_credentials"})

      assert json_response(refused, 400)["error"] == "unauthorized_client"

      tokens = conn |> sign_in("acme", ada.email) |> tokens("acme", client, @redirect)

      introspection =
        build_conn()
        |> basic(api.client_id, api.secret)
        |> post(protocol("acme", "token/introspect"), %{token: tokens["access_token"]})
        |> json_response(200)

      assert introspection["active"] == true
    end
  end

  test "turned-off clients get nothing", %{conn: conn, ada: ada, client: client} do
    {:ok, _off} = Clients.set_enabled(client, false)
    conn = sign_in(conn, "acme", ada.email)
    {_verifier, challenge} = pkce()

    conn =
      get(conn, protocol("acme", "auth"), %{
        response_type: "code",
        client_id: client.client_id,
        redirect_uri: @redirect,
        scope: "openid",
        code_challenge: challenge,
        code_challenge_method: "S256"
      })

    refute location(conn) =~ @redirect
  end

  describe "dynamic registration" do
    defp register(conn \\ build_conn()) do
      conn
      |> put_req_header("content-type", "application/json")
      |> post(
        "/realms/acme/clients-registrations/openid-connect",
        JSON.encode!(%{
          client_name: "MCP Inspector",
          redirect_uris: ["http://localhost:6274/oauth/callback"],
          token_endpoint_auth_method: "none"
        })
      )
    end

    defp discovery do
      build_conn() |> get("/realms/acme/.well-known/openid-configuration") |> json_response(200)
    end

    test "is off by default", %{realm: _realm} do
      assert json_response(register(), 403)
      refute Map.has_key?(discovery(), "registration_endpoint")
    end

    test "open realms take public clients from anyone", %{realm: realm} do
      {:ok, _settings} = Realms.update_oauth_settings(realm, %{client_registration: :open})

      assert discovery()["registration_endpoint"] ==
               base_url() <> "/realms/acme/clients-registrations/openid-connect"

      registered = json_response(register(), 201)
      assert registered["token_endpoint_auth_method"] == "none"

      client = Clients.get(realm, registered["client_id"])
      assert client.kind == :public
      assert client.settings.__meta__.state == :built
      assert {:ok, updated} = Clients.update(client, %{access_token_lifespan: 60})
      assert Clients.get(realm, updated.client_id).settings.access_token_lifespan == 60
    end

    test "authenticated realms take clients from signed-in members", %{
      conn: conn,
      realm: realm,
      ada: ada
    } do
      {:ok, _settings} =
        Realms.update_oauth_settings(realm, %{client_registration: :authenticated})

      assert json_response(register(), 401)

      conn = conn |> sign_in("acme", ada.email) |> put_req_header("origin", base_url())
      assert json_response(register(conn), 201)["client_id"]
    end
  end

  test "discovery lists the standard scopes and claims", %{conn: conn} do
    doc = conn |> get("/realms/acme/.well-known/openid-configuration") |> json_response(200)

    for scope <- ~w(openid profile email address phone offline_access roles web-origins acr basic),
        do: assert(scope in doc["scopes_supported"], scope)

    for claim <- ~w(preferred_username given_name phone_number address),
        do: assert(claim in doc["claims_supported"], claim)
  end
end
