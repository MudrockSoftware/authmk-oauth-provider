defmodule AuthmkOAuthProviderWeb.TwoFactorTest do
  # The second step of signing in, for users with an authenticator app, as
  # a browser without JavaScript goes through it.
  use AuthmkOAuthProviderWeb.ConnCase, async: true

  import AuthmkOAuthProvider.RealmsFixtures
  import AuthmkOAuthProviderWeb.OIDCHelpers

  alias AuthmkOAuthProvider.Clients
  alias AuthmkOAuthProvider.Realms
  alias AuthmkOAuthProvider.Realms.{Members, RealmSession}
  alias AuthmkOAuthProvider.Repo

  @redirect "https://app.test/callback"

  setup %{conn: conn} do
    realm = realm_fixture(name: "acme", display_name: "Acme Corp")
    ada = user_fixture(%{email: "ada@example.com"}, [realm])

    {:ok, client} =
      Clients.create(realm, %{
        client_id: "crm-portal",
        name: "Acme CRM",
        redirect_uris: [@redirect]
      })

    {secret, backup_codes, uri} = enable_two_factor(conn, "acme", ada.email)

    %{
      realm: realm,
      ada: ada,
      client: client,
      secret: secret,
      backup_codes: backup_codes,
      uri: uri
    }
  end

  # Turns 2FA on through authmk's API, as an account page would.
  defp enable_two_factor(conn, realm, email) do
    conn = sign_in(conn, realm, email)

    enabled =
      conn
      |> put_req_header("origin", base_url())
      |> post("/realms/#{realm}/auth/two-factor/enable", %{password: password()})

    %{"totp_uri" => uri, "backup_codes" => codes} = json_response(enabled, 200)
    %{"secret" => secret} = uri |> URI.parse() |> Map.get(:query) |> URI.decode_query()
    secret = Base.decode32!(secret, padding: false)

    confirmed =
      conn
      |> recycle()
      |> put_req_header("origin", base_url())
      |> post("/realms/#{realm}/auth/two-factor/verify-totp", %{code: code(secret, -1)})

    assert json_response(confirmed, 200)
    {secret, codes, uri}
  end

  # A code for the period `offset` periods from now. authmk takes this
  # period's code and the one before, each once: turning 2FA on uses the
  # previous period's, so signing in can use this one.
  defp code(secret, offset),
    do: NimbleTOTP.verification_code(secret, time: System.os_time(:second) + offset * 30)

  defp document(conn), do: conn |> html_response(200) |> LazyHTML.from_document()
  defp has?(document, selector), do: not Enum.empty?(LazyHTML.query(document, selector))

  defp form(document, id) do
    form = LazyHTML.query(document, "form##{id}")
    [action] = LazyHTML.attribute(form, "action")
    inputs = LazyHTML.query(form, "input[type=hidden]")

    {action,
     Map.new(Enum.zip(LazyHTML.attribute(inputs, "name"), LazyHTML.attribute(inputs, "value")))}
  end

  defp submit(conn, {action, fields}, extra) do
    conn
    |> recycle()
    |> put_req_header("origin", base_url())
    |> put_req_header("content-type", "application/x-www-form-urlencoded")
    |> post(action, URI.encode_query(Map.merge(fields, extra)))
  end

  defp path_of(url), do: url |> URI.parse() |> then(&(&1.path <> "?" <> (&1.query || "")))

  # The authorization request, then the password: lands on the second step.
  defp password_step(conn, client, email, extra \\ %{}) do
    login = authorize(conn, "acme", client.client_id, @redirect)
    page = get(recycle(conn), path_of(login))
    fields = Map.merge(%{"email" => email, "password" => password()}, extra)
    submit(page, form(document(page), "sign-in-form"), fields)
  end

  test "authenticator apps show the realm", %{uri: uri} do
    assert uri =~ "otpauth://totp/"

    assert uri |> URI.parse() |> Map.get(:query) |> URI.decode_query() |> Map.get("issuer") ==
             "Acme Corp"
  end

  test "the password leads to the code, and the code to the client", %{
    conn: conn,
    ada: ada,
    client: client,
    secret: secret
  } do
    after_password = password_step(build_conn(), client, ada.email)
    assert after_password.status == 303
    step = location(after_password)
    assert step =~ "/realms/acme/login/two-factor?oauth_query="

    # Not signed in yet: the request can't go on.
    page = get(recycle(after_password), step)
    doc = document(page)
    assert has?(doc, "#two-factor-code[autocomplete=one-time-code]")
    {action, _fields} = form = form(doc, "two-factor-form")
    assert action == "/realms/acme/auth/two-factor/verify-totp"

    verified = submit(page, form, %{code: code(secret, 0)})
    assert verified.status == 303
    continue = location(verified)
    assert continue =~ "/realms/acme/login/continue?oauth_query="

    page = get(recycle(verified), continue)
    back = submit(page, form(document(page), "continue-form"), %{})
    assert location(back) =~ @redirect <> "?code="
    _ = conn
  end

  test "a wrong code comes back with a message", %{ada: ada, client: client} do
    after_password = password_step(build_conn(), client, ada.email)
    page = get(recycle(after_password), location(after_password))

    failed = submit(page, form(document(page), "two-factor-form"), %{code: "000000"})
    assert location(failed) =~ "/realms/acme/login/two-factor?"
    assert location(failed) =~ "error=invalid_two_factor_code"

    doc = document(get(recycle(failed), location(failed)))
    assert has?(doc, "#two-factor-error")
    assert has?(doc, "#two-factor-form")
  end

  test "too many wrong codes start again from the password", %{ada: ada, client: client} do
    after_password = password_step(build_conn(), client, ada.email)
    page = get(recycle(after_password), location(after_password))
    form = form(document(page), "two-factor-form")

    last =
      Enum.reduce(1..5, page, fn _attempt, conn -> submit(conn, form, %{code: "000000"}) end)

    assert location(last) =~ "error=too_many_two_factor_attempts"

    doc = document(get(recycle(last), location(last)))
    assert has?(doc, "#two-factor-restart")
    refute has?(doc, "#two-factor-form")
  end

  test "a backup code works once", %{ada: ada, client: client, backup_codes: [backup | _]} do
    after_password = password_step(build_conn(), client, ada.email)
    page = get(recycle(after_password), location(after_password))

    [href] =
      page
      |> document()
      |> LazyHTML.query("#two-factor-other-method")
      |> LazyHTML.attribute("href")

    page = get(recycle(page), href)
    {action, _fields} = form = form(document(page), "two-factor-form")
    assert action == "/realms/acme/auth/two-factor/verify-backup-code"

    verified = submit(page, form, %{code: backup})
    assert location(verified) =~ "/realms/acme/login/continue?"

    again = password_step(build_conn(), client, ada.email)
    page = get(recycle(again), href)
    failed = submit(page, form(document(page), "two-factor-form"), %{code: backup})
    assert location(failed) =~ "error=invalid_two_factor_code"
  end

  test "a trusted browser skips the code next time", %{ada: ada, client: client, secret: secret} do
    after_password = password_step(build_conn(), client, ada.email)
    page = get(recycle(after_password), location(after_password))

    verified =
      submit(page, form(document(page), "two-factor-form"), %{
        "code" => code(secret, 0),
        "trust_device" => "true"
      })

    assert location(verified) =~ "/login/continue?"

    # Signed out, the same browser signs in with the password alone.
    signed_out =
      verified
      |> recycle()
      |> put_req_header("origin", base_url())
      |> post("/realms/acme/auth/sign-out", %{})

    again = password_step(recycle(signed_out), client, ada.email)
    assert location(again) =~ "/realms/acme/login/continue?"
  end

  test "a member turned off during the second step gets no session", %{
    realm: realm,
    ada: ada,
    client: client,
    secret: secret
  } do
    after_password = password_step(build_conn(), client, ada.email)
    page = get(recycle(after_password), location(after_password))
    {:ok, _member} = Members.set_enabled(realm, ada.id, false)

    failed = submit(page, form(document(page), "two-factor-form"), %{"code" => code(secret, 0)})
    assert location(failed) =~ "error=invalid_credentials"
  end

  test "someone who can't sign in to the realm never gets the second step", %{ada: ada} do
    other = realm_fixture(name: "globex")

    {:ok, client} =
      Clients.create(other, %{client_id: "globex-app", redirect_uris: [@redirect]})

    login = authorize(build_conn(), "globex", client.client_id, @redirect)
    page = get(build_conn(), path_of(login))

    failed =
      submit(page, form(document(page), "sign-in-form"), %{email: ada.email, password: password()})

    assert location(failed) =~ "/realms/globex/login?"
    assert location(failed) =~ "error=invalid_credentials"
    refute location(failed) =~ "two-factor"
  end

  test "remember me and the browser's other realms carry over the second step", %{
    realm: realm,
    ada: ada,
    client: client,
    secret: secret,
    backup_codes: [backup | _]
  } do
    {:ok, _realm} = Realms.update(realm, %{remember_me: true})
    globex = realm_fixture(name: "globex")
    {:ok, _member} = Members.add(globex, ada.id)

    # Already signed in to another realm in this browser.
    browser =
      build_conn()
      |> sign_in("globex", ada.email)
      |> put_req_header("origin", base_url())
      |> post("/realms/globex/auth/two-factor/verify-backup-code", %{code: backup})

    assert json_response(browser, 200)
    %RealmSession{session_id: first} = Repo.get_by!(RealmSession, realm_id: globex.id)

    after_password =
      password_step(recycle(browser), client, ada.email, %{"remember_me" => "true"})

    page = get(recycle(after_password), location(after_password))
    verified = submit(page, form(document(page), "two-factor-form"), %{"code" => code(secret, 0)})
    assert location(verified) =~ "/realms/acme/login/continue?"

    sessions = Map.new(Repo.all(RealmSession), &{&1.realm_id, &1})
    assert %{remember_me: true, session_id: session} = sessions[realm.id]
    assert %{session_id: ^session} = sessions[globex.id]
    refute session == first
  end
end
