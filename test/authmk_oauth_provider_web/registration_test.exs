defmodule AuthmkOAuthProviderWeb.RegistrationTest do
  # Registration, email verification, and password reset through a realm's
  # pages, as a browser without JavaScript uses them.
  use AuthmkOAuthProviderWeb.ConnCase, async: true

  import AuthmkOAuthProvider.RealmsFixtures
  import AuthmkOAuthProviderWeb.OIDCHelpers
  import Swoosh.TestAssertions

  alias AuthmkOAuthProvider.{Auth, Clients, Realms}
  alias AuthmkOAuthProvider.Realms.{Members, Profile, Sessions}
  alias Plug.Conn.Query

  @redirect "https://app.test/callback"

  setup do
    %{realm: realm_fixture(name: "acme", display_name: "Acme Corp")}
  end

  defp document(conn), do: conn |> html_response(200) |> LazyHTML.from_document()
  defp has?(doc, selector), do: not Enum.empty?(LazyHTML.query(doc, selector))

  defp form(doc, id) do
    form = LazyHTML.query(doc, "form##{id}")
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
    |> post(action, Query.encode(Map.merge(fields, extra)))
  end

  defp allow_registration(realm, attrs \\ %{}) do
    {:ok, _settings} =
      Realms.update_login_settings(realm, Map.merge(%{registration_allowed: true}, attrs))
  end

  defp user(email), do: Authmk.Testing.get_user_by(Auth, email: email)

  defp register(conn, extra) do
    page = get(conn, "/realms/acme/register")
    submit(page, form(document(page), "register-form"), extra)
  end

  describe "registration" do
    test "is closed by default", %{conn: conn} do
      assert redirected_to(get(conn, "/realms/acme/register")) == "/realms/acme/login"
      refute has?(document(get(conn, "/realms/acme/login")), "#register")

      conn =
        conn
        |> put_req_header("origin", base_url())
        |> post("/realms/acme/auth/sign-up/email", %{
          name: "Eve",
          email: "eve@example.com",
          password: password()
        })

      assert json_response(conn, 403)["error"]["code"] == "sign_up_disabled"
    end

    test "makes a member with their profile values, signed in", %{conn: conn, realm: realm} do
      allow_registration(realm)

      {:ok, _attribute} =
        Profile.create_attribute(realm, %{name: "department", registration: :required})

      {:ok, _hidden} = Profile.create_attribute(realm, %{name: "internal_id"})

      doc = document(get(conn, "/realms/acme/login"))
      assert has?(doc, "#register")

      doc = document(get(conn, "/realms/acme/register"))
      assert has?(doc, "#register-attribute-department[required]")
      refute has?(doc, "#register-attribute-internal_id")

      done =
        register(conn, %{
          "name" => "Grace Hopper",
          "email" => "grace@example.com",
          "password" => password(),
          "attributes" => %{"department" => "Navy"}
        })

      assert done.status == 303
      assert redirected_to(done, 303) == "/realms/acme/login"

      grace = user("grace@example.com")
      assert grace.name == "Grace Hopper"
      assert Members.enabled_member?(realm.id, grace.id)
      assert Profile.values(realm, grace.id) == %{"department" => ["Navy"]}
      assert [_session] = Sessions.list(realm, user_id: grace.id)

      # Signed in: the page says so.
      assert has?(document(get(recycle(done), "/realms/acme/login")), "#sign-out-form")
    end

    test "checks the profile and the password policy first", %{conn: conn, realm: realm} do
      allow_registration(realm)
      {:ok, _policy} = Realms.update_password_policy(realm, %{min_length: 20})

      {:ok, _attribute} =
        Profile.create_attribute(realm, %{name: "department", registration: :required})

      missing =
        register(conn, %{"name" => "A", "email" => "a@example.com", "password" => password()})

      assert redirected_to(missing, 303) =~ "/realms/acme/register?error=invalid_attributes"
      assert has?(document(get(recycle(missing), redirected_to(missing, 303))), "#register-error")

      weak =
        register(conn, %{
          "name" => "A",
          "email" => "a@example.com",
          "password" => "short but fine",
          "attributes" => %{"department" => "X"}
        })

      assert redirected_to(weak, 303) =~ "error=password_too_short"
      assert user("a@example.com") == nil
    end

    test "carries an authorization request on", %{conn: conn, realm: realm} do
      allow_registration(realm)

      {:ok, client} =
        Clients.create(realm, %{client_id: "crm-portal", redirect_uris: [@redirect]})

      login = authorize(conn, "acme", client.client_id, @redirect)
      doc = document(get(recycle(conn), URI.parse(login) |> then(&(&1.path <> "?" <> &1.query))))
      [href] = LazyHTML.attribute(LazyHTML.query(doc, "#register"), "href")
      assert href =~ "oauth_query="

      page = get(recycle(conn), href)

      done =
        submit(page, form(document(page), "register-form"), %{
          "name" => "Grace",
          "email" => "grace@example.com",
          "password" => password()
        })

      continue = redirected_to(done, 303)
      assert continue =~ "/realms/acme/login/continue?oauth_query="

      page = get(recycle(done), continue)
      back = submit(page, form(document(page), "continue-form"), %{})
      assert redirected_to(back, 303) =~ @redirect <> "?code="
    end
  end

  describe "email verification" do
    setup %{realm: realm} do
      allow_registration(realm, %{verify_email: true})
      :ok
    end

    test "a new account waits for its link", %{conn: conn, realm: realm} do
      done =
        register(conn, %{
          "name" => "Grace",
          "email" => "grace@example.com",
          "password" => password()
        })

      assert redirected_to(done, 303) =~ "/realms/acme/register?error=email_not_verified"
      assert has?(document(get(recycle(done), redirected_to(done, 303))), "#back-to-sign-in")

      grace = user("grace@example.com")
      assert Members.enabled_member?(realm.id, grace.id)
      assert Sessions.list(realm, user_id: grace.id) == []

      assert_email_sent(fn email ->
        assert email.to == [{"", "grace@example.com"}]
        assert email.text_body =~ "/auth/verify-email?token="
      end)
    end

    test "unverified members get a new link instead of a session", %{conn: conn, realm: realm} do
      ada = user_fixture(%{email: "ada@example.com", email_verified: false}, [realm])

      refused = sign_in_status(conn, ada.email)
      assert refused == {403, "email_not_verified"}
      assert_email_sent(fn email -> assert email.text_body =~ "verify-email" end)

      {:ok, _user} = Authmk.Store.update(Realms.ctx(), :user, ada, %{email_verified: true})
      assert sign_in_status(conn, ada.email) == {200, nil}

      # A wrong password still says only that.
      assert sign_in_status(conn, ada.email, "wrong") == {401, "invalid_credentials"}
    end

    test "verified link lands on the sign-in page with a notice", %{conn: conn} do
      assert has?(document(get(conn, "/realms/acme/login?verified=true")), "#sign-in-notice")
    end
  end

  defp sign_in_status(conn, email, password \\ password()) do
    conn =
      conn
      |> put_req_header("origin", base_url())
      |> post("/realms/acme/auth/sign-in/email", %{email: email, password: password})

    body = json_response(conn, conn.status)
    {conn.status, get_in(body, ["error", "code"])}
  end

  describe "password reset" do
    setup %{realm: realm} do
      %{ada: user_fixture(%{email: "ada@example.com"}, [realm])}
    end

    test "the forgot page sends a link to the reset page", %{conn: conn} do
      doc = document(get(conn, "/realms/acme/login"))
      assert has?(doc, "#forgot-password")

      page = get(conn, "/realms/acme/forgot-password")
      sent = submit(page, form(document(page), "forgot-form"), %{"email" => "ada@example.com"})
      assert redirected_to(sent, 303) == "/realms/acme/forgot-password?sent=true"

      assert has?(
               document(get(recycle(sent), "/realms/acme/forgot-password?sent=true")),
               "#reset-sent"
             )

      assert_email_sent(fn email ->
        assert email.text_body =~ "/auth/reset-password/"
      end)
    end

    test "the reset page sets the new password", %{conn: conn, ada: ada} do
      {:ok, token} =
        Authmk.Verification.create(Realms.ctx(), "reset-password", %{"user_id" => ada.id}, 600)

      page = get(conn, "/realms/acme/reset-password", %{token: token})

      done =
        submit(page, form(document(page), "reset-form"), %{
          "new_password" => "a brand new password"
        })

      assert redirected_to(done, 303) == "/realms/acme/login?reset=true"

      assert has?(
               document(get(recycle(done), "/realms/acme/login?reset=true")),
               "#sign-in-notice"
             )

      assert sign_in_status(build_conn(), ada.email, "a brand new password") == {200, nil}

      # Used once.
      again =
        submit(page, form(document(page), "reset-form"), %{"new_password" => "another one again"})

      assert redirected_to(again, 303) =~ "/realms/acme/reset-password?"
    end

    test "a bad link says so", %{conn: conn} do
      for path <- [
            "/realms/acme/reset-password",
            "/realms/acme/reset-password?error=invalid_token"
          ] do
        assert has?(document(get(conn, path)), "#reset-link-invalid")
      end
    end

    test "realms can turn it off", %{conn: conn, realm: realm, ada: ada} do
      {:ok, _settings} = Realms.update_login_settings(realm, %{reset_password_allowed: false})

      refute has?(document(get(conn, "/realms/acme/login")), "#forgot-password")
      assert redirected_to(get(conn, "/realms/acme/forgot-password")) == "/realms/acme/login"

      assert redirected_to(get(conn, "/realms/acme/reset-password?token=x")) ==
               "/realms/acme/login"

      conn =
        conn
        |> put_req_header("origin", base_url())
        |> post("/realms/acme/auth/request-password-reset", %{email: ada.email, redirect_to: "/x"})

      assert json_response(conn, 403)["error"]["code"] == "reset_password_disabled"
      refute_email_sent()
    end
  end
end
