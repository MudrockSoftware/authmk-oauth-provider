defmodule AuthmkOAuthProvider.ClientsTest do
  use AuthmkOAuthProvider.DataCase, async: true

  import AuthmkOAuthProvider.RealmsFixtures

  alias Authmk.Plugins.JWT
  alias AuthmkOAuthProvider.{Clients, Realms}
  alias AuthmkOAuthProvider.Clients.{Client, Settings}

  @redirect "https://app.test/callback"

  setup do
    %{realm: realm_fixture(), other: realm_fixture()}
  end

  defp errors(changeset), do: errors_on(changeset)

  describe "create/2" do
    test "a confidential client gets a secret, shown once", %{realm: realm} do
      assert {:ok, %Client{} = client} =
               Clients.create(realm, %{
                 client_id: "grafana-web",
                 name: "Grafana",
                 redirect_uris: [@redirect],
                 web_origins: ["+"]
               })

      assert client.kind == :confidential
      assert client.token_endpoint_auth_method == "client_secret_basic"
      assert is_binary(client.secret)
      assert client.standard_flow and not client.service_accounts
      refute client.consent_required

      fetched = Clients.get(realm, "grafana-web")
      assert fetched.secret == nil
      assert fetched.name == "Grafana"
      assert fetched.web_origins == ["+"]
      assert fetched.redirect_uris == [@redirect]
    end

    test "public clients have no secret and need the code flow", %{realm: realm} do
      assert {:ok, client} =
               Clients.create(realm, %{
                 kind: "public",
                 client_id: "spa-portal",
                 redirect_uris: [@redirect]
               })

      assert client.kind == :public
      assert client.token_endpoint_auth_method == "none"
      assert client.secret == nil
      assert client.require_pkce

      assert {:error, changeset} =
               Clients.create(realm, %{
                 kind: "public",
                 standard_flow: false,
                 redirect_uris: [@redirect]
               })

      assert errors(changeset).standard_flow

      assert {:error, changeset} =
               Clients.create(realm, %{
                 kind: "public",
                 service_accounts: true,
                 redirect_uris: [@redirect]
               })

      assert errors(changeset).service_accounts
    end

    test "bearer-only clients get no grants", %{realm: realm} do
      assert {:ok, client} =
               Clients.create(realm, %{kind: "bearer_only", client_id: "orders-api"})

      assert client.kind == :bearer_only
      refute client.standard_flow or client.service_accounts
      assert Settings.grants(client.settings) == []
      assert is_binary(client.secret)
    end

    test "client ids are unique per realm only", %{realm: realm, other: other} do
      attrs = %{client_id: "shared-id", redirect_uris: [@redirect]}
      assert {:ok, _client} = Clients.create(realm, attrs)
      assert {:ok, _client} = Clients.create(other, attrs)
      assert {:error, changeset} = Clients.create(realm, attrs)
      assert errors(changeset).registration
      assert Clients.get(other, "shared-id").realm_id == other.id
    end

    test "bad input is refused", %{realm: realm} do
      assert {:error, changeset} = Clients.create(realm, %{kind: "robot"})
      assert errors(changeset).kind

      assert {:error, changeset} =
               Clients.create(realm, %{redirect_uris: ["http://evil.test/cb"]})

      assert errors(changeset).registration

      assert {:error, changeset} =
               Clients.create(realm, %{
                 redirect_uris: [@redirect],
                 web_origins: ["https://a.test/x"]
               })

      assert errors(changeset).web_origins

      assert {:error, changeset} =
               Clients.create(realm, %{redirect_uris: [@redirect], signing_algorithm: "HS256"})

      assert errors(changeset).signing_algorithm

      assert {:error, changeset} =
               Clients.create(realm, %{
                 redirect_uris: [@redirect],
                 token_endpoint_auth_method: "tls_client_auth"
               })

      assert errors(changeset).token_endpoint_auth_method
    end
  end

  describe "changing clients" do
    setup %{realm: realm} do
      {:ok, client} =
        Clients.create(realm, %{
          client_id: "crm-portal",
          name: "CRM",
          redirect_uris: [@redirect],
          post_logout_redirect_uris: [@redirect]
        })

      %{client: client}
    end

    test "update/2 keeps what it isn't given", %{realm: realm, client: client} do
      assert {:ok, updated} =
               Clients.update(client, %{
                 redirect_uris: [@redirect, "https://app.test/other"],
                 service_accounts: true,
                 consent_required: true,
                 access_token_lifespan: 120,
                 kind: "public"
               })

      assert updated.kind == :confidential
      assert updated.name == "CRM"
      assert updated.post_logout_redirect_uris == [@redirect]
      assert updated.service_accounts and updated.consent_required
      assert updated.settings.access_token_lifespan == 120

      fetched = Clients.get(realm, "crm-portal")
      assert length(fetched.redirect_uris) == 2
      assert fetched.settings.access_token_lifespan == 120

      assert {:error, changeset} = Clients.update(fetched, %{access_token_lifespan: 0})
      assert errors(changeset).access_token_lifespan
    end

    test "turning off, rotating the secret, deleting", %{realm: realm, client: client} do
      assert {:ok, off} = Clients.set_enabled(client, false)
      refute off.enabled
      refute Clients.get(realm, "crm-portal").enabled

      assert {:ok, rotated} = Clients.rotate_secret(client)
      assert is_binary(rotated.secret) and rotated.secret != client.secret

      {:ok, public} =
        Clients.create(realm, %{kind: "public", redirect_uris: [@redirect]})

      assert Clients.rotate_secret(public) == {:error, :no_secret}

      assert :ok = Clients.delete(client)
      assert Clients.get(realm, "crm-portal") == nil
      assert Repo.get(Settings, client.id) == nil
      assert Enum.map(Clients.list(realm), & &1.client_id) == [public.client_id]
    end

    test "deleting the realm deletes its clients", %{realm: realm, client: client} do
      :ok = Realms.delete(realm)
      assert Repo.get(Settings, client.id) == nil
    end
  end

  test "allowed_origins/2 expands + to the redirect URIs' origins" do
    assert Clients.allowed_origins(
             ["+", "https://extra.test"],
             ["https://app.test/cb", "http://localhost:3000/cb", "https://app.test:443/x"]
           ) == ["https://app.test", "http://localhost:3000", "https://extra.test"]
  end

  test "options/2 takes the client's settings over the realm's", %{realm: realm} do
    {:ok, _settings} =
      Realms.update_oauth_settings(realm, %{access_token_lifespan: 600, code_lifespan: 30})

    {:ok, client} =
      Clients.create(realm, %{
        redirect_uris: [@redirect],
        id_token_lifespan: 900,
        signing_algorithm: "ES256",
        require_par: true
      })

    record = %{id: client.id, reference_id: realm.id}

    assert Enum.sort(Clients.options(record, nil)) == [
             access_token_expires_in: 600,
             code_expires_in: 30,
             id_token_expires_in: 900,
             require_pushed_authorization_requests: true,
             signing_algorithm: "ES256"
           ]

    assert Clients.options(%{id: client.id, reference_id: nil}, nil) == []
  end

  test "a new realm's keys are made with it, for every algorithm", %{realm: realm} do
    ctx = %{Realms.ctx() | tenant: realm.id}
    {:ok, %{keys: keys}, _ctx} = JWT.jwks(ctx)
    assert Enum.sort(Enum.map(keys, & &1["alg"])) == ["ES256", "EdDSA", "RS256"]
  end
end
