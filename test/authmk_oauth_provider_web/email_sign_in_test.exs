defmodule AuthmkOAuthProviderWeb.EmailSignInTest do
  # Signing in with a link or a code sent by email, as a browser without
  # JavaScript goes through it.
  use AuthmkOAuthProviderWeb.ConnCase, async: true

  import AuthmkOAuthProvider.RealmsFixtures
  import AuthmkOAuthProviderWeb.OIDCHelpers
  import Swoosh.TestAssertions

  alias AuthmkOAuthProvider.{Clients, Realms, Repo}
  alias AuthmkOAuthProvider.Realms.{Members, RealmSession}

  @redirect "https://app.test/callback"

  setup do
    realm = realm_fixture(name: "acme", display_name: "Acme Corp")
    ada = user_fixture(%{email: "ada@example.com"}, [realm])

    {:ok, client} =
      Clients.create(realm, %{
        client_id: "crm-portal",
        name: "Acme CRM",
        redirect_uris: [@redirect]
      })

    %{realm: realm, ada: ada, client: client}
  end

  defp allow(realm, settings) do
    {:ok, _settings} = Realms.update_login_settings(realm, settings)
    :ok
  end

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

  # The authorization request's sign-in page.
  defp login_page(conn, client) do
    login = authorize(conn, "acme", client.client_id, @redirect)
    get(recycle(conn), path_of(login))
  end

  defp link_href(conn, id) do
    [href] = conn |> document() |> LazyHTML.query("##{id}") |> LazyHTML.attribute("href")
    href
  end

  defp signed_in?(realm),
    do: Repo.get_by(RealmSession, realm_id: realm.id) != nil

  defp sent_email do
    assert_receive {:email, email}
    email
  end

  # 2FA on through authmk's API: the previous period's code turns it on,
  # so this period's is left for signing in.
  defp enable_two_factor(email) do
    conn = sign_in(build_conn(), "acme", email) |> put_req_header("origin", base_url())
    enabled = post(conn, "/realms/acme/auth/two-factor/enable", %{password: password()})
    %{"totp_uri" => uri} = json_response(enabled, 200)
    %{"secret" => secret} = uri |> URI.parse() |> Map.get(:query) |> URI.decode_query()
    secret = Base.decode32!(secret, padding: false)

    conn
    |> recycle()
    |> put_req_header("origin", base_url())
    |> post("/realms/acme/auth/two-factor/verify-totp", %{code: totp(secret, -1)})
    |> json_response(200)

    Repo.delete_all(RealmSession)
    secret
  end

  defp totp(secret, offset),
    do: NimbleTOTP.verification_code(secret, time: System.os_time(:second) + offset * 30)

  defp code_in(email), do: Regex.run(~r/\b(\d{6})\b/, email.text_body, capture: :all_but_first)

  describe "both off (the default)" do
    test "the sign-in page offers neither, and authmk refuses them", %{client: client} do
      page = login_page(build_conn(), client)
      refute has?(document(page), "#sign-in-without-password")

      assert redirected_to(get(build_conn(), "/realms/acme/login/email-link")) ==
               "/realms/acme/login"

      assert redirected_to(get(build_conn(), "/realms/acme/login/email-code")) ==
               "/realms/acme/login"

      for {path, params} <- [
            {"/realms/acme/auth/sign-in/magic-link", %{email: "ada@example.com"}},
            {"/realms/acme/auth/email-otp/send-verification-otp",
             %{email: "ada@example.com", type: "sign-in"}}
          ] do
        conn = build_conn() |> put_req_header("origin", base_url()) |> post(path, params)
        assert json_response(conn, 404)["error"]["code"] == "feature_disabled"
      end

      refute_email_sent()
    end
  end

  describe "sign-in links" do
    setup %{realm: realm}, do: allow(realm, %{magic_link: true})

    test "the link signs in and carries on with the request", %{realm: realm, client: client} do
      page = login_page(build_conn(), client)
      href = link_href(page, "sign-in-with-link")
      assert href =~ "/realms/acme/login/email-link?oauth_query="

      page = get(recycle(page), href)

      sent =
        submit(page, form(document(page), "email-link-form"), %{"email" => "ada@example.com"})

      assert location(sent) =~ "/realms/acme/login/email-link?"
      assert location(sent) =~ "sent=true"
      assert has?(document(get(recycle(sent), location(sent))), "#email-link-sent")

      email = sent_email()
      assert email.to == [{"", "ada@example.com"}]
      assert email.subject == "Sign in to Acme Corp"
      [url] = Regex.run(~r{http://\S+/magic-link/verify\?\S+}, email.text_body)
      assert url =~ "http://localhost:4002/realms/acme/auth/magic-link/verify?token="
      refute signed_in?(realm)

      opened = get(recycle(sent), path_of(url))
      assert location(opened) =~ "/realms/acme/login/continue?oauth_query="
      assert signed_in?(realm)

      # Once only.
      again = get(build_conn(), path_of(url))
      assert location(again) =~ "/realms/acme/login/email-link?"
      assert location(again) =~ "error="
    end

    test "the link keeps the remember me choice", %{realm: realm} do
      {:ok, realm} = Realms.update(realm, %{remember_me: true})

      for {extra, remembered} <- [{%{"remember_me" => "true"}, true}, {%{}, false}] do
        extra = Map.put(extra, "email", "ada@example.com")
        page = get(build_conn(), "/realms/acme/login/email-link")
        assert has?(document(page), "#email-link-remember-me")
        sent = submit(page, form(document(page), "email-link-form"), extra)
        [url] = Regex.run(~r{http://\S+/magic-link/verify\?\S+}, sent_email().text_body)
        get(recycle(sent), path_of(url))

        assert [%{remember_me: ^remembered}] = Repo.all(RealmSession)
        Repo.delete_all(RealmSession)
      end

      # A realm without remember me offers no choice, and never remembers.
      {:ok, _realm} = Realms.update(realm, %{remember_me: false})
      page = get(build_conn(), "/realms/acme/login/email-link")
      refute has?(document(page), "#email-link-remember-me")
      assert {_action, %{"remember_me" => "false"}} = form(document(page), "email-link-form")
    end

    test "only members get one, and the answer is the same", %{client: client} do
      user_fixture(%{email: "eve@example.com"}, [])
      page = get(build_conn(), "/realms/acme/login/email-link")
      form = form(document(page), "email-link-form")

      for email <- ["eve@example.com", "nobody@example.com"] do
        sent = submit(page, form, %{"email" => email})
        assert location(sent) =~ "sent=true"
      end

      refute_email_sent()
      _ = client
    end

    test "a member turned off gets none", %{realm: realm, ada: ada} do
      {:ok, _member} = Members.set_enabled(realm, ada.id, false)
      page = get(build_conn(), "/realms/acme/login/email-link")
      submit(page, form(document(page), "email-link-form"), %{"email" => "ada@example.com"})
      refute_email_sent()
    end

    test "with 2FA on, the link leads to the second step", %{realm: realm, client: client} do
      secret = enable_two_factor("ada@example.com")

      page = login_page(build_conn(), client)
      page = get(recycle(page), link_href(page, "sign-in-with-link"))
      submit(page, form(document(page), "email-link-form"), %{"email" => "ada@example.com"})
      [url] = Regex.run(~r{http://\S+/magic-link/verify\?\S+}, sent_email().text_body)

      opened = get(recycle(page), path_of(url))
      assert location(opened) =~ "error=additional_verification_required"
      refute signed_in?(realm)

      step = get(recycle(opened), path_of(location(opened)))
      assert redirected_to(step) =~ "/realms/acme/login/two-factor?oauth_query="

      page = get(recycle(step), redirected_to(step))

      verified =
        submit(page, form(document(page), "two-factor-form"), %{"code" => totp(secret, 0)})

      assert location(verified) =~ "/realms/acme/login/continue?oauth_query="
      assert signed_in?(realm)
    end
  end

  describe "sign-in codes" do
    setup %{realm: realm}, do: allow(realm, %{email_code: true})

    test "the code signs in and carries on with the request", %{realm: realm, client: client} do
      page = login_page(build_conn(), client)
      href = link_href(page, "sign-in-with-code")
      page = get(recycle(page), href)
      doc = document(page)
      assert has?(doc, "#email-code-email")

      asked = submit(page, form(doc, "email-code-form"), %{"email" => "ada@example.com"})
      doc = document(asked)
      assert has?(doc, "#email-code-otp[autocomplete=one-time-code]")

      email = sent_email()
      assert email.subject == "Your sign-in code for Acme Corp"
      [code] = code_in(email)
      refute signed_in?(realm)

      signed_in = submit(asked, form(doc, "email-code-form"), %{"otp" => code})
      assert redirected_to(signed_in) =~ "/realms/acme/login/continue?oauth_query="
      assert signed_in?(realm)
    end

    test "a wrong code keeps the address; too many need a new code", %{client: client} do
      page = get(recycle(login_page(build_conn(), client)), "/realms/acme/login/email-code")

      asked =
        submit(page, form(document(page), "email-code-form"), %{"email" => "ada@example.com"})

      form = form(document(asked), "email-code-form")
      assert form |> elem(1) |> Map.get("email") == "ada@example.com"

      wrong = submit(asked, form, %{"otp" => "000000"})
      doc = document(wrong)
      assert has?(doc, "#email-code-error")
      assert has?(doc, "#email-code-otp")

      last =
        Enum.reduce(1..2, wrong, fn _try, conn -> submit(conn, form, %{"otp" => "000000"}) end)

      doc = document(last)
      assert has?(doc, "#email-code-error")
      assert has?(doc, "#email-code-email")
    end

    test "only members get one, and the answer is the same" do
      page = get(build_conn(), "/realms/acme/login/email-code")

      asked =
        submit(page, form(document(page), "email-code-form"), %{"email" => "nobody@example.com"})

      assert has?(document(asked), "#email-code-otp")
      refute_email_sent()
    end

    test "the code comes in the page's language", %{realm: realm} do
      {:ok, _settings} =
        Realms.update_localization_settings(realm, %{supported_locales: "en tr"})

      page = get(build_conn(), "/realms/acme/login/email-code?locale=tr")
      submit(page, form(document(page), "email-code-form"), %{"email" => "ada@example.com"})
      assert sent_email().html_body =~ ~s(lang="tr")
    end

    test "codes only sign in" do
      for {path, params} <- [
            {"/realms/acme/auth/email-otp/send-verification-otp",
             %{email: "ada@example.com", type: "forget-password"}},
            {"/realms/acme/auth/forget-password/email-otp", %{email: "ada@example.com"}},
            {"/realms/acme/auth/email-otp/reset-password",
             %{email: "ada@example.com", otp: "123456", password: "x"}}
          ] do
        conn = build_conn() |> put_req_header("origin", base_url()) |> post(path, params)
        assert conn.status in [400, 404]
      end

      refute_email_sent()
    end
  end
end
