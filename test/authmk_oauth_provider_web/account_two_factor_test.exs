defmodule AuthmkOAuthProviderWeb.AccountTwoFactorTest do
  # A realm member turning two-factor authentication on and off from the
  # realm's account page, without JavaScript.
  use AuthmkOAuthProviderWeb.ConnCase, async: true

  import AuthmkOAuthProvider.RealmsFixtures
  import AuthmkOAuthProviderWeb.OIDCHelpers

  alias AuthmkOAuthProvider.Realms.Members
  alias AuthmkOAuthProvider.Repo

  @page "/realms/acme/account/two-factor"

  setup do
    realm = realm_fixture(name: "acme", display_name: "Acme Corp")
    ada = user_fixture(%{email: "ada@example.com"}, [realm])
    %{realm: realm, ada: ada, conn: sign_in(build_conn(), "acme", ada.email)}
  end

  defp document(conn), do: conn |> html_response(200) |> LazyHTML.from_document()
  defp has?(document, selector), do: not Enum.empty?(LazyHTML.query(document, selector))
  defp text(document, selector), do: document |> LazyHTML.query(selector) |> LazyHTML.text()

  defp post_form(conn, path, params) do
    conn
    |> recycle()
    |> put_req_header("origin", base_url())
    |> post(path, params)
  end

  # As a browser posts a form, which authmk answers with a redirect.
  defp submit(conn, path, params) do
    conn
    |> recycle()
    |> put_req_header("origin", base_url())
    |> put_req_header("content-type", "application/x-www-form-urlencoded")
    |> post(path, URI.encode_query(params))
  end

  defp code(secret, offset),
    do: NimbleTOTP.verification_code(secret, time: System.os_time(:second) + offset * 30)

  # The setup page after the password: its key and the form's fields.
  defp set_up(conn) do
    page = post_form(conn, @page, %{"password" => password()})
    doc = document(page)
    secret = doc |> text("#two-factor-secret") |> String.replace(" ", "")
    [uri] = doc |> LazyHTML.query("#two-factor-uri") |> LazyHTML.attribute("href")
    codes = doc |> LazyHTML.query("#backup-codes li") |> Enum.map(&LazyHTML.text/1)

    {page, doc, Base.decode32!(secret, padding: false),
     %{"totp_uri" => uri, "backup_codes" => codes}}
  end

  test "signed out, the page sends you to sign in" do
    conn = get(build_conn(), @page)
    assert redirected_to(conn) == "/realms/acme/login"
  end

  test "signed in to another realm only, the page sends you to sign in", %{ada: ada} do
    globex = realm_fixture(name: "globex")
    {:ok, _member} = Members.add(globex, ada.id)
    conn = sign_in(build_conn(), "globex", ada.email)

    assert redirected_to(get(conn, @page)) == "/realms/acme/login"

    # authmk's own endpoint within the realm says no as well.
    enabled = post_form(conn, "/realms/acme/auth/two-factor/enable", %{password: password()})
    assert json_response(enabled, 401)
  end

  test "the signed-in page links to it", %{conn: conn} do
    doc = document(get(conn, "/realms/acme/login"))
    assert [@page] = doc |> LazyHTML.query("#account-two-factor") |> LazyHTML.attribute("href")
  end

  test "set up with the password, then a code from the app turns it on", %{conn: conn, ada: ada} do
    doc = document(get(conn, @page))
    assert has?(doc, "#enable-two-factor-form")
    refute has?(doc, "#disable-two-factor-form")

    {page, doc, secret, fields} = set_up(conn)
    assert has?(doc, "#two-factor-qr-code svg")
    assert fields["totp_uri"] =~ "otpauth://totp/"
    assert fields["totp_uri"] =~ "issuer=Acme%20Corp"
    assert length(fields["backup_codes"]) == 10
    # Set up, not on yet: signing in still asks for the password only.
    refute Repo.reload(ada).two_factor_enabled

    # A wrong code shows the same key and codes again.
    wrong = post_form(page, @page <> "/confirm", Map.put(fields, "code", "000000"))
    doc = document(wrong)
    assert has?(doc, "#two-factor-error")

    assert doc |> text("#two-factor-secret") |> String.replace(" ", "") ==
             Base.encode32(secret, padding: false)

    assert doc |> LazyHTML.query("#backup-codes li") |> Enum.map(&LazyHTML.text/1) ==
             fields["backup_codes"]

    confirmed = post_form(wrong, @page <> "/confirm", Map.put(fields, "code", code(secret, -1)))
    assert redirected_to(confirmed) == @page <> "?enabled=true"

    doc = document(get(recycle(confirmed), @page <> "?enabled=true"))
    assert has?(doc, "#two-factor-notice")
    assert has?(doc, "#backup-codes-form")
    assert has?(doc, "#disable-two-factor-form")
    refute has?(doc, "#enable-two-factor-form")
  end

  test "a wrong password says so", %{conn: conn} do
    failed = post_form(conn, @page, %{"password" => "not the password"})
    assert redirected_to(failed) == @page <> "?error=invalid_password"
    assert has?(document(get(recycle(failed), redirected_to(failed))), "#two-factor-error")
  end

  test "new backup codes replace the old ones, and turning off needs the password", %{
    conn: conn,
    ada: ada
  } do
    {page, _doc, secret, fields} = set_up(conn)
    on = post_form(page, @page <> "/confirm", Map.put(fields, "code", code(secret, -1)))
    assert redirected_to(on) =~ "enabled=true"

    new_codes = post_form(on, @page <> "/backup-codes", %{"password" => password()})
    doc = document(new_codes)
    codes = doc |> LazyHTML.query("#backup-codes li") |> Enum.map(&LazyHTML.text/1)
    assert length(codes) == 10
    assert MapSet.disjoint?(MapSet.new(codes), MapSet.new(fields["backup_codes"]))

    # Turning off posts straight to authmk, back here either way.
    [action] =
      new_codes
      |> recycle()
      |> get(@page)
      |> document()
      |> LazyHTML.query("#disable-two-factor-form")
      |> LazyHTML.attribute("action")

    assert action == "/realms/acme/auth/two-factor/disable"

    redirects = %{
      "authmk_redirect" => @page <> "?disabled=true",
      "authmk_error_redirect" => @page
    }

    wrong = submit(new_codes, action, Map.put(redirects, "password", "nope"))
    assert location(wrong) =~ @page <> "?error=invalid_password"
    assert Repo.reload(ada).two_factor_enabled

    off = submit(wrong, action, Map.put(redirects, "password", password()))
    assert location(off) == @page <> "?disabled=true"
    refute Repo.reload(ada).two_factor_enabled
  end
end
