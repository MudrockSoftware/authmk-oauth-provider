defmodule AuthmkOAuthProviderWeb.RealmSignInTest do
  # Phase 1's "done when": two realms side by side, a user signs in only to
  # realms they are a member of, and lockouts and password policies don't
  # leak between realms.
  use AuthmkOAuthProviderWeb.ConnCase, async: true

  import AuthmkOAuthProvider.RealmsFixtures

  alias Authmk.Plugins.OAuthProvider
  alias AuthmkOAuthProvider.{Auth, Realms, Repo}
  alias AuthmkOAuthProvider.Realms.{Lockouts, Members, RealmSession, Sessions}

  @origin "http://localhost:4002"
  @redirect_uri "https://app.test/callback"
  @verifier "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
  @challenge :sha256 |> :crypto.hash(@verifier) |> Base.url_encode64(padding: false)

  setup do
    acme = realm_fixture(name: "acme")
    globex = realm_fixture(name: "globex")
    %{acme: acme, globex: globex}
  end

  defp browser(conn), do: put_req_header(conn, "origin", @origin)

  defp sign_in(conn, realm, email, password \\ password()) do
    conn
    |> browser()
    |> post("/realms/#{realm}/auth/sign-in/email", %{email: email, password: password})
  end

  defp error_code(conn), do: json_response(conn, conn.status)["error"]["code"]

  test "members sign in to their realms only", %{conn: conn, acme: acme} do
    ada = user_fixture(%{email: "ada@example.com"}, [acme])

    assert sign_in(conn, "acme", ada.email).status == 200

    # A member of another realm fails as a wrong password does.
    wrong = sign_in(conn, "acme", ada.email, "not the password")
    outsider = sign_in(conn, "globex", ada.email)
    assert {outsider.status, error_code(outsider)} == {401, "invalid_credentials"}
    assert {wrong.status, error_code(wrong)} == {401, "invalid_credentials"}

    # So does a turned-off member.
    {:ok, _member} = Members.set_enabled(acme, ada.id, false)
    assert sign_in(conn, "acme", ada.email).status == 401
  end

  test "signing in needs a known, enabled realm", %{conn: conn, acme: acme} do
    ada = user_fixture(%{}, [acme])

    conn_without =
      conn |> browser() |> post("/auth/sign-in/email", %{email: ada.email, password: password()})

    assert {conn_without.status, error_code(conn_without)} == {404, "realm_required"}

    assert json_response(sign_in(conn, "initech", ada.email), 404)["error"] == "realm_not_found"

    {:ok, _acme} = Realms.update(acme, %{enabled: false})
    assert sign_in(conn, "acme", ada.email).status == 404
  end

  test "sign-up is closed", %{conn: conn} do
    conn =
      conn
      |> browser()
      |> post("/realms/acme/auth/sign-up/email", %{email: "new@example.com", password: password()})

    assert {conn.status, error_code(conn)} == {403, "sign_up_disabled"}
  end

  test "a lockout in one realm doesn't reach the other", %{conn: conn, acme: acme, globex: globex} do
    ada = user_fixture(%{}, [acme, globex])
    {:ok, _policy} = Realms.update_brute_force_policy(acme, %{max_failures: 2})

    for _ <- 1..2, do: assert(sign_in(conn, "acme", ada.email, "guess").status == 401)
    assert Lockouts.locked?(acme, ada.id)

    # The right password fails too, the same way.
    locked = sign_in(conn, "acme", ada.email)
    assert {locked.status, error_code(locked)} == {401, "invalid_credentials"}

    assert sign_in(conn, "globex", ada.email).status == 200
    refute Lockouts.locked?(globex, ada.id)

    :ok = Lockouts.unlock(acme, ada.id)
    assert sign_in(conn, "acme", ada.email).status == 200
  end

  test "a successful sign-in clears the count", %{conn: conn, acme: acme} do
    ada = user_fixture(%{}, [acme])

    assert sign_in(conn, "acme", ada.email, "guess").status == 401
    assert Lockouts.get(acme, ada.id).failures == 1
    assert sign_in(conn, "acme", ada.email).status == 200
    assert Lockouts.get(acme, ada.id) == nil
  end

  test "usernames sign in the same way", %{conn: conn, acme: acme} do
    {:ok, _policy} = Realms.update_brute_force_policy(acme, %{max_failures: 1})
    ada = user_fixture(%{username: "ada"}, [acme])

    post = fn password ->
      conn
      |> browser()
      |> post("/realms/acme/auth/sign-in/username", %{username: "ada", password: password})
    end

    assert post.("guess").status == 401
    assert Lockouts.locked?(acme, ada.id)
    assert post.(password()).status == 401
  end

  test "each realm's password policy applies to passwords set through it", %{
    conn: conn,
    acme: acme,
    globex: globex
  } do
    ada = user_fixture(%{email: "ada@example.com"}, [acme, globex])
    {:ok, _policy} = Realms.update_password_policy(acme, %{min_uppercase: 1, min_digits: 1})

    change = fn realm, current, new ->
      conn
      |> sign_in(realm, ada.email, current)
      |> recycle()
      |> browser()
      |> post("/realms/#{realm}/auth/change-password", %{
        current_password: current,
        new_password: new
      })
    end

    weak = change.("acme", password(), "lowercase only")
    assert {weak.status, error_code(weak)} == {422, "password_too_weak"}

    assert change.("globex", password(), "lowercase only").status == 200
    assert change.("acme", "lowercase only", "Upper and 1 digit").status == 200

    # Not the email, nor (with a history) a recent password.
    {:ok, _policy} =
      Realms.update_password_policy(acme, %{min_uppercase: 0, min_digits: 0, history: 3})

    assert error_code(change.("acme", "Upper and 1 digit", "ADA@example.com")) ==
             "password_is_email"

    assert error_code(change.("acme", "Upper and 1 digit", "lowercase only")) ==
             "password_recently_used"

    assert change.("acme", "Upper and 1 digit", "something new entirely").status == 200
  end

  test "password resets follow the realm's policy", %{conn: conn, acme: acme} do
    ada = user_fixture(%{username: "ada.lovelace"}, [acme])
    {:ok, _policy} = Realms.update_password_policy(acme, %{min_length: 12})

    {:ok, token} =
      Authmk.Verification.create(Realms.ctx(), "reset-password", %{"user_id" => ada.id}, 600)

    reset = fn password ->
      conn
      |> browser()
      |> post("/realms/acme/auth/reset-password", %{token: token, new_password: password})
    end

    assert error_code(reset.("short pass")) == "password_too_short"
    assert error_code(reset.("Ada.Lovelace")) == "password_is_username"
    assert reset.("a long new password").status == 200
  end

  test "breached passwords are refused when the realm asks", %{conn: conn, acme: acme} do
    ada = user_fixture(%{}, [acme])
    {:ok, _policy} = Realms.update_password_policy(acme, %{breached: true})

    hash = :sha |> :crypto.hash("password123") |> Base.encode16()
    Req.Test.stub(Auth, &Req.Test.text(&1, String.slice(hash, 5..-1//1) <> ":42\r\n"))

    conn =
      conn
      |> sign_in("acme", ada.email)
      |> recycle()
      |> browser()
      |> post("/realms/acme/auth/change-password", %{
        current_password: password(),
        new_password: "password123"
      })

    assert {conn.status, error_code(conn)} == {422, "password_compromised"}
  end

  describe "OAuth" do
    setup %{acme: acme, globex: globex} do
      clients =
        for realm <- [acme, globex], into: %{} do
          {:ok, client} =
            OAuthProvider.create_client(
              Auth,
              %{"redirect_uris" => [@redirect_uri], "scope" => "openid email"},
              tenant: realm.id,
              skip_consent: true
            )

          {realm.name, client}
        end

      %{clients: clients}
    end

    defp authorize(conn, realm, client) do
      get(conn, "/realms/#{realm}/auth/oauth2/authorize", %{
        response_type: "code",
        client_id: client.client_id,
        redirect_uri: @redirect_uri,
        scope: "openid email",
        state: "xyz",
        code_challenge: @challenge,
        code_challenge_method: "S256"
      })
    end

    defp location(conn), do: conn |> get_resp_header("location") |> hd()

    test "a realm's clients need a sign-in through that realm", %{
      conn: conn,
      acme: acme,
      globex: globex,
      clients: clients
    } do
      ada = user_fixture(%{}, [acme, globex])

      # Signed in through globex only: acme asks for a sign-in.
      conn = conn |> sign_in("globex", ada.email) |> recycle()
      redirect = location(authorize(conn, "acme", clients["acme"]))
      assert redirect =~ "http://localhost:4002/realms/acme/login?"

      conn = conn |> recycle() |> authorize("globex", clients["globex"])
      assert location(conn) =~ @redirect_uri <> "?code="

      # Signing in through acme keeps the globex sign-in.
      conn = conn |> recycle() |> sign_in("acme", ada.email) |> recycle()
      assert location(authorize(conn, "acme", clients["acme"])) =~ @redirect_uri <> "?code="
      assert location(authorize(recycle(conn), "globex", clients["globex"])) =~ "?code="
      assert [_one] = Sessions.list(acme, user_id: ada.id)
      assert [_one] = Sessions.list(globex, user_id: ada.id)
    end

    test "only members get codes", %{conn: conn, acme: acme, globex: globex, clients: clients} do
      ada = user_fixture(%{}, [globex])
      conn = conn |> sign_in("globex", ada.email) |> recycle()

      # Even with a realm session (made here directly), a non-member is refused.
      session = Repo.get_by!(RealmSession, realm_id: globex.id).session_id
      :ok = Sessions.record(acme.id, %{id: session, user_id: ada.id}, false)

      assert location(authorize(conn, "acme", clients["acme"])) =~ "error=access_denied"
    end

    test "a realm session ends after the realm's idle time", %{
      conn: conn,
      acme: acme,
      clients: clients
    } do
      ada = user_fixture(%{}, [acme])
      {:ok, acme} = Realms.update(acme, %{session_idle_timeout: 300})
      conn = conn |> sign_in("acme", ada.email) |> recycle()
      assert location(authorize(conn, "acme", clients["acme"])) =~ "?code="

      idle = DateTime.add(DateTime.utc_now(:second), -301)
      Repo.update_all(RealmSession, set: [last_seen_at: idle])

      assert location(authorize(recycle(conn), "acme", clients["acme"])) =~ "/realms/acme/login?"
      assert Sessions.list(acme) == []
    end

    test "prompt=none says login_required without a realm session", %{
      conn: conn,
      acme: acme,
      clients: clients
    } do
      ada = user_fixture(%{}, [acme])
      conn = conn |> sign_in("acme", ada.email) |> recycle()
      [realm_session] = Sessions.list(acme)
      :ok = Sessions.revoke(acme, realm_session.id)

      conn =
        get(conn, "/realms/acme/auth/oauth2/authorize", %{
          response_type: "code",
          client_id: clients["acme"].client_id,
          redirect_uri: @redirect_uri,
          scope: "openid",
          prompt: "none",
          code_challenge: @challenge,
          code_challenge_method: "S256"
        })

      assert location(conn) =~ "error=login_required"
    end

    test "tokens come from the realm's issuer, signed with its keys", %{
      conn: conn,
      acme: acme,
      clients: clients
    } do
      ada = user_fixture(%{}, [acme])
      client = clients["acme"]
      conn = conn |> sign_in("acme", ada.email) |> recycle()
      code = conn |> authorize("acme", client) |> location() |> URI.parse()
      code = URI.decode_query(code.query)["code"]

      credentials = Base.encode64(client.client_id <> ":" <> client.client_secret)

      tokens =
        build_conn()
        |> put_req_header("authorization", "Basic " <> credentials)
        |> post("/realms/acme/auth/oauth2/token", %{
          grant_type: "authorization_code",
          code: code,
          redirect_uri: @redirect_uri,
          code_verifier: @verifier
        })
        |> json_response(200)

      keys = build_conn() |> get("/realms/acme/auth/jwks") |> json_response(200)
      other_keys = build_conn() |> get("/realms/globex/auth/jwks") |> json_response(200)

      for token <- [tokens["id_token"], tokens["access_token"]] do
        %{"kid" => kid, "alg" => "RS256"} = token |> JOSE.JWS.peek_protected() |> JSON.decode!()
        key = Enum.find(keys["keys"], &(&1["kid"] == kid))
        refute Enum.any?(other_keys["keys"], &(&1["kid"] == kid))

        assert {true, %JOSE.JWT{fields: claims}, _jws} =
                 JOSE.JWT.verify_strict(JOSE.JWK.from_map(key), ["RS256"], token)

        assert claims["iss"] == "http://localhost:4002/realms/acme"
        assert claims["sub"] == ada.id
      end
    end
  end

  test "remember me uses the realm's longer lifetimes", %{acme: acme} do
    {:ok, acme} =
      Realms.update(acme, %{
        remember_me: true,
        remember_me_idle_timeout: 86_400,
        remember_me_max_lifespan: 604_800
      })

    assert Sessions.lifetimes(acme, true) == {86_400, 604_800}
    assert Sessions.lifetimes(acme, false) == {1_800, 36_000}
    {:ok, acme} = Realms.update(acme, %{remember_me: false})
    assert Sessions.lifetimes(acme, true) == {1_800, 36_000}
  end
end
