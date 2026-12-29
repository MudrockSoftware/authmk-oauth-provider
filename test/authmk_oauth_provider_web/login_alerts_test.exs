defmodule AuthmkOAuthProviderWeb.LoginAlertsTest do
  use AuthmkOAuthProviderWeb.ConnCase, async: true

  import AuthmkOAuthProvider.RealmsFixtures
  import AuthmkOAuthProviderWeb.OIDCHelpers
  import Swoosh.TestAssertions

  alias AuthmkOAuthProvider.{LoginAlerts, Realms}

  @firefox "Mozilla/5.0 (X11; Linux x86_64; rv:140.0) Gecko/20100101 Firefox/140.0"

  setup do
    realm = realm_fixture(name: "acme", display_name: "Acme Corp")
    ada = user_fixture(%{email: "ada@example.com"}, [realm])
    %{realm: realm, ada: ada}
  end

  # A browser: the sign-in page gives it its id, then it signs in.
  defp browser_sign_in(conn \\ build_conn()) do
    page = get(conn, "/realms/acme/login")
    assert page.resp_cookies[LoginAlerts.cookie()] || page.req_cookies[LoginAlerts.cookie()]

    page
    |> recycle()
    |> put_req_header("origin", base_url())
    |> put_req_header("user-agent", @firefox)
    |> post("/realms/acme/auth/sign-in/email", %{email: "ada@example.com", password: password()})
    |> tap(&assert(&1.status == 200))
  end

  test "the sign-in page gives a browser its id once" do
    page = get(build_conn(), "/realms/acme/login")
    %{value: id, http_only: true, same_site: "Lax"} = page.resp_cookies[LoginAlerts.cookie()]
    assert byte_size(id) == 43

    again = get(recycle(page), "/realms/acme/login")
    refute Map.has_key?(again.resp_cookies, LoginAlerts.cookie())
  end

  describe "with alerts on" do
    setup %{realm: realm} do
      {:ok, _settings} = Realms.update_login_settings(realm, %{login_alerts: true})
      :ok
    end

    test "a new browser gets an alert; the first sign-in and known browsers don't" do
      first = browser_sign_in()
      refute_email_sent()

      # The same browser again.
      browser_sign_in(recycle(first))
      refute_email_sent()

      # Another browser.
      browser_sign_in()
      assert_receive {:email, email}, 1_000
      assert email.to == [{"", "ada@example.com"}]
      assert email.subject == "New sign-in to your Acme Corp account"
      assert email.text_body =~ "Firefox / Linux"
      assert email.text_body =~ "http://localhost:4002/realms/acme/account/two-factor"
    end
  end

  test "without alerts on, a new browser gets none" do
    browser_sign_in()
    browser_sign_in()
    refute_receive {:email, _email}, 100
  end

  test "browsers are named from fixed lists" do
    assert LoginAlerts.describe_browser(@firefox) == "Firefox / Linux"

    assert LoginAlerts.describe_browser(
             "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
           ) == "Safari / macOS"

    assert LoginAlerts.describe_browser("<script>evil</script>") == "-"
    assert LoginAlerts.describe_browser(nil) == "-"
  end
end
