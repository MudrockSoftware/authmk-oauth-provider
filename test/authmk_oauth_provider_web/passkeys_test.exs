defmodule AuthmkOAuthProviderWeb.PasskeysTest do
  # Passkeys within a realm, with authmk's software authenticator standing
  # in for the browser's WebAuthn (assets/js/passkeys.ts).
  use AuthmkOAuthProviderWeb.ConnCase, async: true

  import AuthmkOAuthProvider.RealmsFixtures
  import AuthmkOAuthProviderWeb.OIDCHelpers

  alias Authmk.Testing.FakeAuthenticator
  alias AuthmkOAuthProvider.{Realms, Repo}
  alias AuthmkOAuthProvider.Realms.{Members, RealmSession}

  @page "/realms/acme/account/passkeys"

  setup do
    realm = realm_fixture(name: "acme", display_name: "Acme Corp")
    ada = user_fixture(%{email: "ada@example.com"}, [realm])
    %{realm: realm, ada: ada}
  end

  defp allow(%{realm: realm}) do
    {:ok, _settings} = Realms.update_login_settings(realm, %{passkeys: true})
    :ok
  end

  defp api(conn, path, body \\ %{}) do
    conn
    |> recycle()
    |> put_req_header("origin", base_url())
    |> put_req_header("content-type", "application/json")
    |> post(path, Jason.encode!(body))
  end

  defp authenticator(opts \\ []), do: FakeAuthenticator.new([origin: base_url()] ++ opts)

  # Adds a passkey to the signed-in conn's user, as the account page does.
  defp register(conn, authenticator, name \\ nil) do
    options = api(conn, "/realms/acme/auth/passkey/generate-register-options")
    response = FakeAuthenticator.register(authenticator, json_response(options, 200))
    body = if name, do: %{response: response, name: name}, else: %{response: response}
    api(options, "/realms/acme/auth/passkey/verify-registration", body)
  end

  defp sign_in_with(conn, authenticator) do
    options = api(conn, "/realms/acme/auth/passkey/generate-authenticate-options")

    {_authenticator, response} =
      FakeAuthenticator.authenticate(authenticator, json_response(options, 200))

    api(options, "/realms/acme/auth/passkey/verify-authentication", %{response: response})
  end

  defp document(conn), do: conn |> html_response(200) |> LazyHTML.from_document()
  defp has?(document, selector), do: not Enum.empty?(LazyHTML.query(document, selector))

  defp submit(conn, path, params) do
    conn
    |> recycle()
    |> put_req_header("origin", base_url())
    |> put_req_header("content-type", "application/x-www-form-urlencoded")
    |> post(path, URI.encode_query(params))
  end

  describe "off (the default)" do
    test "no button, no page, and authmk refuses them", %{ada: ada} do
      refute has?(document(get(build_conn(), "/realms/acme/login")), "#passkey-sign-in")

      conn = sign_in(build_conn(), "acme", ada.email)
      assert redirected_to(get(conn, @page)) == "/realms/acme/account/two-factor"
      refute has?(document(get(recycle(conn), "/realms/acme/login")), "#account-passkeys")

      options = api(build_conn(), "/realms/acme/auth/passkey/generate-authenticate-options")
      assert json_response(options, 404)["error"]["code"] == "feature_disabled"
      assert json_response(register_options(conn), 404)["error"]["code"] == "feature_disabled"
    end
  end

  describe "per realm" do
    setup :allow

    test "authenticators show the realm, on its public URL", %{ada: ada} do
      conn = sign_in(build_conn(), "acme", ada.email)
      options = json_response(register_options(conn), 200)
      assert options["rp"] == %{"id" => "localhost", "name" => "Acme Corp"}
    end
  end

  defp register_options(conn),
    do: api(conn, "/realms/acme/auth/passkey/generate-register-options")

  describe "on" do
    setup :allow

    test "the sign-in page has the button, hidden until WebAuthn is there" do
      doc = document(get(build_conn(), "/realms/acme/login"))
      assert has?(doc, "#passkey-sign-in[data-passkey=sign-in][hidden]")

      assert ["/realms/acme/auth"] =
               doc |> LazyHTML.query("#passkey-sign-in") |> LazyHTML.attribute("data-auth-path")
    end

    test "add a passkey, then sign in with it", %{realm: realm, ada: ada} do
      key = authenticator()
      conn = sign_in(build_conn(), "acme", ada.email)
      assert json_response(register(conn, key, "Laptop"), 200)

      doc = document(get(recycle(conn), @page))
      assert has?(doc, "#passkeys li")
      assert has?(doc, "#passkey-add-form[data-passkey=register]")
      assert doc |> LazyHTML.query("#passkeys li p.font-medium") |> LazyHTML.text() == "Laptop"

      Repo.delete_all(RealmSession)
      signed_in = sign_in_with(build_conn(), key)
      assert json_response(signed_in, 200)["user"]["email"] == "ada@example.com"
      assert Repo.get_by(RealmSession, realm_id: realm.id)
    end

    test "only the realm's enabled members sign in with one", %{realm: realm, ada: ada} do
      key = authenticator()
      conn = sign_in(build_conn(), "acme", ada.email)
      assert json_response(register(conn, key), 200)

      {:ok, _member} = Members.set_enabled(realm, ada.id, false)
      refused = sign_in_with(build_conn(), key)
      assert json_response(refused, 401)["error"]["code"] == "invalid_credentials"
    end

    test "adding one needs a live sign-in through the realm", %{ada: ada} do
      globex = realm_fixture(name: "globex")
      {:ok, _member} = Members.add(globex, ada.id)
      conn = sign_in(build_conn(), "globex", ada.email)

      assert json_response(register_options(conn), 401)
      assert redirected_to(get(recycle(conn), @page)) == "/realms/acme/login"
    end

    test "rename and remove without JavaScript", %{ada: ada} do
      conn = sign_in(build_conn(), "acme", ada.email)
      registered = register(conn, authenticator())
      %{"passkey" => %{"id" => id}} = json_response(registered, 200)

      renamed =
        submit(registered, "/realms/acme/auth/passkey/update-passkey", %{
          "id" => id,
          "name" => "Phone",
          "authmk_redirect" => @page <> "?renamed=true",
          "authmk_error_redirect" => @page
        })

      assert redirected_to(renamed, 303) == @page <> "?renamed=true"
      doc = document(get(recycle(renamed), @page <> "?renamed=true"))
      assert has?(doc, "#passkeys-notice")
      assert doc |> LazyHTML.query("#passkeys li p.font-medium") |> LazyHTML.text() == "Phone"

      removed =
        submit(renamed, "/realms/acme/auth/passkey/delete-passkey", %{
          "id" => id,
          "authmk_redirect" => @page <> "?removed=true",
          "authmk_error_redirect" => @page
        })

      assert redirected_to(removed, 303) == @page <> "?removed=true"
      assert has?(document(get(recycle(removed), @page)), "#passkeys-empty")
    end

    test "a passkey that didn't verify the user still asks for the second factor", %{ada: ada} do
      conn = sign_in(build_conn(), "acme", ada.email)
      key = authenticator(user_verified: false)
      assert json_response(register(conn, key), 200)
      Repo.update!(Ecto.Changeset.change(ada, two_factor_enabled: true))

      body = json_response(sign_in_with(build_conn(), key), 200)
      assert body["two_factor_redirect"] == true
    end
  end
end
