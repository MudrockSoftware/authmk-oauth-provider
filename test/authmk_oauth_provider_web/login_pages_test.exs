defmodule AuthmkOAuthProviderWeb.LoginPagesTest do
  # A realm's sign-in pages as a browser without JavaScript sees them: the
  # authorization request, sign-in, continue, consent, and sign-out.
  use AuthmkOAuthProviderWeb.ConnCase, async: true

  import AuthmkOAuthProvider.RealmsFixtures
  import AuthmkOAuthProviderWeb.OIDCHelpers

  alias AuthmkOAuthProvider.{Clients, Consents, Realms}
  alias AuthmkOAuthProvider.Realms.Sessions

  @redirect "https://app.test/callback"

  setup do
    realm = realm_fixture(name: "acme", display_name: "Acme Corp")
    ada = user_fixture(%{email: "ada@example.com", username: "ada"}, [realm])

    {:ok, client} =
      Clients.create(realm, %{
        client_id: "crm-portal",
        name: "Acme CRM",
        redirect_uris: [@redirect],
        post_logout_redirect_uris: [@redirect]
      })

    %{realm: realm, ada: ada, client: client}
  end

  defp document(conn), do: conn |> html_response(200) |> LazyHTML.from_document()

  defp form(document, id) do
    form = LazyHTML.query(document, "form##{id}")
    [action] = LazyHTML.attribute(form, "action")
    inputs = LazyHTML.query(form, "input[type=hidden]")

    fields =
      Enum.zip(LazyHTML.attribute(inputs, "name"), LazyHTML.attribute(inputs, "value"))
      |> Map.new()

    {action, fields}
  end

  defp has?(document, selector), do: not Enum.empty?(LazyHTML.query(document, selector))

  # A form post as a browser sends it.
  defp submit(conn, {action, fields}, extra \\ %{}) do
    conn
    |> recycle()
    |> put_req_header("origin", base_url())
    |> put_req_header("content-type", "application/x-www-form-urlencoded")
    |> post(action, URI.encode_query(Map.merge(fields, extra)))
  end

  defp path_of(url), do: url |> URI.parse() |> then(&(&1.path <> "?" <> (&1.query || "")))

  defp start(conn, client, params \\ %{}) do
    login = authorize(conn, "acme", client.client_id, @redirect, params)
    assert login =~ base_url() <> "/realms/acme/login?"
    get(recycle(conn), path_of(login))
  end

  test "signing in carries the request on to the client", %{conn: conn, ada: ada, client: client} do
    page = start(conn, client)
    doc = document(page)
    assert has?(doc, "#client")
    assert LazyHTML.text(LazyHTML.query(doc, "#realm-name")) == "Acme Corp"
    assert page |> get_resp_header("cache-control") == ["no-store"]

    signed_in = submit(page, form(doc, "sign-in-form"), %{email: ada.email, password: password()})
    assert signed_in.status == 303
    continue = location(signed_in)
    assert continue =~ "/realms/acme/login/continue?oauth_query="

    page = get(recycle(signed_in), continue)
    doc = document(page)
    assert has?(doc, "form#continue-form[data-auto-submit]")

    back = submit(page, form(doc, "continue-form"))
    assert back.status == 303
    assert location(back) =~ @redirect <> "?code="
  end

  test "a wrong password comes back to the page with a message", %{
    conn: conn,
    ada: ada,
    client: client
  } do
    page = start(conn, client)

    failed =
      submit(page, form(document(page), "sign-in-form"), %{email: ada.email, password: "no"})

    assert failed.status == 303
    assert location(failed) =~ "/realms/acme/login?"
    assert location(failed) =~ "error=invalid_credentials"

    doc = document(get(recycle(failed), location(failed)))
    assert has?(doc, "#sign-in-error")
    assert has?(doc, "#sign-in-form")
  end

  test "usernames sign in on their own form", %{conn: conn, ada: ada, client: client} do
    doc = document(start(conn, client))
    [href] = LazyHTML.attribute(LazyHTML.query(doc, "#sign-in-with-username"), "href")

    page = get(recycle(conn), href)
    doc = document(page)
    assert has?(doc, "#sign-in-username")
    {action, _fields} = form = form(doc, "sign-in-form")
    assert action == "/realms/acme/auth/sign-in/username"

    signed_in = submit(page, form, %{username: "ada", password: password()})
    assert location(signed_in) =~ "/login/continue?"
    _ = ada
  end

  test "consent: allow sends a code, deny sends access_denied", %{
    conn: conn,
    ada: ada,
    client: client
  } do
    {:ok, client} = Clients.update(client, %{consent_required: true})
    conn = sign_in(conn, "acme", ada.email)

    consent = authorize(conn, "acme", client.client_id, @redirect, scope: "openid email profile")
    assert consent =~ "/realms/acme/consent?"

    page = get(recycle(conn), path_of(consent))
    doc = document(page)
    assert has?(doc, "#scope-email")
    assert has?(doc, "#scope-profile")
    refute has?(doc, "#scope-openid")

    form = form(doc, "consent-form")
    denied = submit(page, form, %{accept: "false"})
    assert location(denied) =~ @redirect <> "?error=access_denied"

    allowed = submit(page, form, %{accept: "true"})
    assert location(allowed) =~ @redirect <> "?code="

    # Consented once: the next request goes straight through.
    again =
      authorize(recycle(allowed), "acme", client.client_id, @redirect, scope: "openid email")

    assert again =~ @redirect <> "?code="

    # Until the consent is revoked.
    realm = Realms.get_by_name("acme")
    assert [%{client_id: "crm-portal", scopes: scopes}] = Consents.list(realm, ada.id)
    assert "email" in scopes
    :ok = Consents.revoke(realm, ada.id, "crm-portal")
    assert Consents.list(realm, ada.id) == []
    assert authorize(recycle(allowed), "acme", client.client_id, @redirect) =~ "/consent?"
  end

  test "signing out without an ID token is confirmed on a page", %{
    conn: conn,
    ada: ada,
    client: client,
    realm: realm
  } do
    conn = sign_in(conn, "acme", ada.email)

    confirm =
      conn
      |> get(protocol("acme", "logout"), %{
        client_id: client.client_id,
        post_logout_redirect_uri: @redirect,
        state: "bye"
      })
      |> location()

    assert confirm =~ "/realms/acme/logout?"
    page = get(recycle(conn), path_of(confirm))
    doc = document(page)
    assert has?(doc, "#logout-cancel")

    out = submit(page, form(doc, "logout-form"))
    assert location(out) == @redirect <> "?state=bye"
    assert Sessions.list(realm) == []
  end

  test "the sign-in page without a request shows who is signed in", %{
    conn: conn,
    ada: ada,
    realm: realm
  } do
    {:ok, _realm} = Realms.update(realm, %{remember_me: true})
    doc = document(get(conn, "/realms/acme/login"))
    assert has?(doc, "#sign-in-remember-me")

    doc = conn |> sign_in("acme", ada.email) |> get("/realms/acme/login") |> document()
    assert has?(doc, "#sign-out-form")
  end

  test "pages without their request go back to sign-in", %{conn: conn} do
    for page <- ~w(/realms/acme/consent /realms/acme/logout /realms/acme/login/continue) do
      assert redirected_to(get(conn, page)) == "/realms/acme/login"
    end

    # Continuing needs a sign-in.
    conn = get(conn, "/realms/acme/login/continue", %{oauth_query: "x"})
    assert redirected_to(conn) == "/realms/acme/login?oauth_query=x"
  end
end
