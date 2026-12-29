defmodule AuthmkOAuthProviderWeb.AccountPageTest do
  # A realm member's account page, without JavaScript: details, password,
  # sessions, and apps.
  use AuthmkOAuthProviderWeb.ConnCase, async: true

  import AuthmkOAuthProvider.RealmsFixtures
  import AuthmkOAuthProviderWeb.OIDCHelpers
  import Swoosh.TestAssertions

  alias AuthmkOAuthProvider.{Clients, Consents}
  alias AuthmkOAuthProvider.Realms.{Members, Profile, Sessions}

  @page "/realms/acme/account"
  @redirect "https://app.test/callback"

  setup do
    realm = realm_fixture(name: "acme")
    ada = user_fixture(%{email: "ada@example.com"}, [realm])
    %{realm: realm, ada: ada, conn: sign_in(build_conn(), "acme", ada.email)}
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

  defp location_path(conn),
    do: conn |> get_resp_header("location") |> hd() |> URI.parse() |> Map.get(:path)

  test "only for someone signed in through the realm", %{realm: realm} do
    assert redirected_to(get(build_conn(), @page)) == "/realms/acme/login"
    other = realm_fixture(name: "globex")
    bob = user_fixture(%{email: "bob@example.com"}, [realm, other])

    assert redirected_to(get(sign_in(build_conn(), "globex", bob.email), @page)) ==
             "/realms/acme/login"
  end

  test "changing the name and the password", %{conn: conn, ada: ada} do
    page = get(conn, @page)
    assert has?(document(page), "#details-form")

    saved =
      submit(page, "/realms/acme/auth/update-user", %{
        "name" => "Ada Lovelace",
        "authmk_redirect" => @page <> "?saved=true",
        "authmk_error_redirect" => @page
      })

    assert get_resp_header(saved, "location") |> hd() =~ "saved=true"
    assert has?(document(get(recycle(saved), location(saved))), "#account-notice")

    assert AuthmkOAuthProvider.Repo.get_by(
             Authmk.Store.module(AuthmkOAuthProvider.Realms.ctx(), :user),
             id: ada.id
           ).name ==
             "Ada Lovelace"

    wrong =
      submit(page, "/realms/acme/auth/change-password", %{
        "current_password" => "not it",
        "new_password" => "another long password",
        "authmk_redirect" => @page <> "?password_changed=true",
        "authmk_error_redirect" => @page
      })

    assert get_resp_header(wrong, "location") |> hd() =~ "error="
    assert location_path(wrong) == @page

    changed =
      submit(page, "/realms/acme/auth/change-password", %{
        "current_password" => password(),
        "new_password" => "another long password",
        "authmk_redirect" => @page <> "?password_changed=true",
        "authmk_error_redirect" => @page
      })

    assert get_resp_header(changed, "location") |> hd() =~ "password_changed=true"
    assert sign_in(build_conn(), "acme", ada.email, "another long password")
  end

  test "names can't change through another realm's session", %{realm: realm} do
    other = realm_fixture(name: "globex")
    bob = user_fixture(%{email: "bob@example.com"}, [realm, other])
    conn = sign_in(build_conn(), "globex", bob.email)

    denied =
      conn
      |> put_req_header("origin", base_url())
      |> post("/realms/acme/auth/update-user", %{name: "Mallory"})

    assert json_response(denied, 401)["error"]["code"] == "unauthorized"
  end

  test "the realm's profile attributes", %{conn: conn, realm: realm, ada: ada} do
    {:ok, _} = Profile.create_attribute(realm, %{name: "department", account: :required})

    {:ok, _} =
      Profile.create_attribute(realm, %{name: "skills", multivalued: true, account: :optional})

    {:ok, _} = Profile.create_attribute(realm, %{name: "badge", account: :read_only})
    {:ok, _} = Profile.create_attribute(realm, %{name: "internal", account: :hidden})
    {:ok, _} = Profile.put(realm, ada.id, :admin, %{"badge" => "B-7", "internal" => "x"})

    page = get(conn, @page)
    document = document(page)
    assert has?(document, "#profile-form #profile-department[required]")
    assert has?(document, "#profile-form textarea#profile-skills")
    assert has?(document, "#profile-badge")
    refute has?(document, "#profile-badge input")
    refute has?(document, "#profile-internal")

    missing =
      page |> recycle() |> post(@page <> "/profile", %{"attributes" => %{"department" => ""}})

    assert html_response(missing, 422)
    assert has?(LazyHTML.from_document(missing.resp_body), "#account-error")

    saved =
      page
      |> recycle()
      |> post(@page <> "/profile", %{
        "attributes" => %{
          "department" => "Research",
          "skills" => "maths\r\nengines",
          # Read-only and hidden ones can't change from here.
          "badge" => "B-1",
          "internal" => "y"
        }
      })

    assert redirected_to(saved) == @page <> "?profile_saved=true"

    assert Profile.values(realm, ada.id) == %{
             "badge" => ["B-7"],
             "department" => ["Research"],
             "internal" => ["x"],
             "skills" => ["maths", "engines"]
           }
  end

  test "changing the email address: the current address approves, the new one confirms", %{
    conn: conn,
    ada: ada
  } do
    page = get(conn, @page)
    assert has?(document(page), "#email-form")

    sent =
      submit(page, "/realms/acme/auth/change-email", %{
        "new_email" => "ada@lovelace.test",
        "callback_url" => @page <> "?email_changed=true",
        "authmk_redirect" => @page <> "?email_change=sent",
        "authmk_error_redirect" => @page
      })

    assert redirected_to(sent, 303) == @page <> "?email_change=sent"

    approve =
      receive do
        {:email, %{to: [{_, "ada@example.com"}]} = email} ->
          Regex.run(
            ~r{http://localhost:4002(/realms/acme/auth/change-email/confirm\S+)},
            email.text_body,
            capture: :all_but_first
          )
      after
        1000 -> flunk("no approval email")
      end

    [approve] = approve
    approved = get(build_conn(), approve)
    assert redirected_to(approved) =~ "/realms/acme/account?email_changed=true"

    assert_email_sent(fn email ->
      assert email.to == [{"", "ada@lovelace.test"}]
      send(self(), {:verify, email.text_body})
    end)

    assert_received {:verify, body}

    [verify] =
      Regex.run(~r{http://localhost:4002(/realms/acme/auth/verify-email\S+)}, body,
        capture: :all_but_first
      )

    assert redirected_to(get(build_conn(), verify)) =~ "/realms/acme/account?email_changed=true"

    assert Authmk.Store.get_by(AuthmkOAuthProvider.Realms.ctx(), :user, id: ada.id).email ==
             "ada@lovelace.test"
  end

  test "the email form needs a live sign-in through the realm", %{realm: realm} do
    other = realm_fixture(name: "globex")
    bob = user_fixture(%{email: "bob@example.com"}, [realm, other])
    conn = sign_in(build_conn(), "globex", bob.email)

    refused =
      submit(conn, "/realms/acme/auth/change-email", %{
        "new_email" => "bob@new.test",
        "callback_url" => @page
      })

    assert refused.status in [401, 403]
  end

  test "leaving the realm", %{conn: conn, realm: realm, ada: ada} do
    other = realm_fixture(name: "globex")
    {:ok, _} = Members.add(other, ada.id)
    page = get(conn, @page)
    assert has?(document(page), "#leave-form")

    unconfirmed = page |> recycle() |> post(@page <> "/leave", %{})
    assert redirected_to(unconfirmed) == @page <> "?error=confirm_leave"
    assert Members.get(realm, ada.id)

    left = page |> recycle() |> post(@page <> "/leave", %{"confirm" => "true"})
    assert redirected_to(left) == "/realms/acme/login?left=true"
    refute Members.get(realm, ada.id)
    assert Members.get(other, ada.id)
    assert Sessions.list(realm, user_id: ada.id) == []
    assert redirected_to(get(recycle(left), @page)) == "/realms/acme/login"
  end

  test "signing out another session", %{conn: conn, realm: realm, ada: ada} do
    _phone = sign_in(build_conn(), "acme", ada.email)
    [_, _] = sessions = Sessions.list(realm, user_id: ada.id)
    page = get(conn, @page)

    {[this], [other]} =
      Enum.split_with(sessions, &(&1.session_id == page.assigns.current_session_id))

    assert has?(document(page), "#account-session-#{other.id} form")
    refute has?(document(page), "#account-session-#{this.id} form")

    ended = page |> recycle() |> post(@page <> "/sessions/end", %{"session_id" => other.id})
    assert redirected_to(ended) == @page <> "?session_ended=true"
    assert [%{id: this_id}] = Sessions.list(realm, user_id: ada.id)
    assert this_id == this.id
  end

  test "removing an app's access", %{conn: conn, realm: realm, ada: ada} do
    {:ok, client} =
      Clients.create(realm, %{
        client_id: "grafana-web",
        redirect_uris: [@redirect],
        consent_required: true
      })

    consent = authorize(conn, "acme", client.client_id, @redirect, scope: "openid profile")
    oauth_query = URI.decode_query(URI.parse(consent).query)["oauth_query"]

    allowed =
      conn
      |> recycle()
      |> put_req_header("origin", base_url())
      |> post("/realms/acme/auth/oauth2/consent", %{oauth_query: oauth_query, accept: true})

    assert json_response(allowed, 200)["url"] =~ @redirect <> "?code="
    assert [%{client_id: "grafana-web"}] = Consents.list(realm, ada.id)

    page = get(conn, @page)
    assert has?(document(page), "#account-app-grafana-web")
    revoked = page |> recycle() |> post(@page <> "/apps/revoke", %{"client_id" => "grafana-web"})
    assert redirected_to(revoked) == @page <> "?app_revoked=true"
    assert Consents.list(realm, ada.id) == []
  end
end
