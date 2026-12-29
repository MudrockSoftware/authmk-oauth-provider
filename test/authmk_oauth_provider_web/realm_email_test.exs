defmodule AuthmkOAuthProviderWeb.RealmEmailTest do
  use AuthmkOAuthProviderWeb.ConnCase, async: true

  import AuthmkOAuthProvider.RealmsFixtures
  import AuthmkOAuthProvider.DataCase, only: [errors_on: 1]
  import Swoosh.TestAssertions

  alias AuthmkOAuthProvider.{Emails, Realms, Repo}
  alias AuthmkOAuthProvider.Realms.EmailSettings

  @origin "http://localhost:4002"

  setup do
    acme = realm_fixture(name: "acme", display_name: "Acme Inc.")
    globex = realm_fixture(name: "globex")
    ada = user_fixture(%{email: "ada@example.com"}, [acme])
    %{acme: acme, globex: globex, ada: ada}
  end

  defp request_reset(conn, path, email) do
    conn
    |> put_req_header("origin", @origin)
    |> post(path, %{email: email, redirect_to: @origin <> "/reset"})
  end

  describe "password reset links" do
    test "come from the realm", %{conn: conn} do
      conn = request_reset(conn, "/realms/acme/auth/request-password-reset", "ada@example.com")
      assert json_response(conn, 200) == %{"status" => true}

      assert_email_sent(fn email ->
        assert email.from == {"Acme Inc.", "no-reply@id.test"}
        assert email.to == [{"", "ada@example.com"}]
        assert email.subject == "Reset your password for Acme Inc."
        assert email.text_body =~ "http://localhost:4002/realms/acme/auth/reset-password/"
        assert email.html_body =~ "Acme Inc."
        send(self(), {:reset_email, email})
      end)

      # The link works under the realm, and goes on to the redirect_to page.
      assert_received {:reset_email, email}

      [link] =
        Regex.run(~r{http://localhost:4002/realms/acme/auth/reset-password/\S+}, email.text_body)

      conn = get(build_conn(), link)
      assert "http://localhost:4002/reset?token=" <> _ = redirected_to(conn)
    end

    test "come in the page's language, or the browser's", %{conn: conn} do
      conn
      |> put_req_header("origin", @origin)
      |> post("/realms/acme/auth/request-password-reset", %{
        email: "ada@example.com",
        redirect_to: @origin <> "/reset",
        locale: "tr"
      })

      assert_email_sent(fn email ->
        assert email.subject == "Acme Inc. için parolanızı sıfırlayın"
        assert email.html_body =~ ~s(lang="tr")
      end)

      conn
      |> recycle()
      |> put_req_header("accept-language", "tr-TR,en;q=0.5")
      |> request_reset("/realms/acme/auth/request-password-reset", "ada@example.com")

      assert_email_sent(subject: "Acme Inc. için parolanızı sıfırlayın")
    end

    test "carry the realm's branding", %{conn: conn, acme: acme} do
      {:ok, _branding} =
        Realms.update_branding(acme, %{
          logo_url: "https://cdn.example.com/acme.png",
          primary_color: "#0b5394"
        })

      request_reset(conn, "/realms/acme/auth/request-password-reset", "ada@example.com")

      assert_email_sent(fn email ->
        assert email.html_body =~ ~s(src="https://cdn.example.com/acme.png")
        assert email.html_body =~ "background-color:#0b5394;color:#ffffff"
      end)
    end

    test "use the realm's sender", %{conn: conn, acme: acme} do
      {:ok, _settings} =
        Realms.update_email_settings(acme, %{
          from_address: "accounts@acme.test",
          from_name: "Acme accounts",
          reply_to: "help@acme.test"
        })

      request_reset(conn, "/realms/acme/auth/request-password-reset", "ada@example.com")

      assert_email_sent(fn email ->
        assert email.from == {"Acme accounts", "accounts@acme.test"}
        assert email.reply_to == {"", "help@acme.test"}
      end)
    end

    test "go only to the realm's enabled members", %{conn: conn, acme: acme, ada: ada} do
      # Not a member of globex: the same answer as an unknown address.
      conn1 = request_reset(conn, "/realms/globex/auth/request-password-reset", ada.email)
      assert json_response(conn1, 200) == %{"status" => true}

      conn2 = request_reset(conn, "/realms/globex/auth/request-password-reset", "nobody@x.test")
      assert json_response(conn2, 200) == %{"status" => true}
      refute_email_sent()

      {:ok, _member} = Realms.Members.set_enabled(acme, ada.id, false)
      request_reset(conn, "/realms/acme/auth/request-password-reset", ada.email)
      refute_email_sent()
    end

    test "need a realm", %{conn: conn} do
      conn = request_reset(conn, "/auth/request-password-reset", "ada@example.com")
      assert json_response(conn, 404)["error"]["code"] == "realm_required"
      refute_email_sent()
    end
  end

  describe "email settings" do
    test "keep a realm's SMTP password encrypted", %{acme: acme} do
      {:ok, settings} =
        Realms.update_email_settings(acme, %{
          smtp_host: "smtp.acme.test",
          smtp_port: 465,
          smtp_security: "tls",
          smtp_username: "acme",
          smtp_password: "smtp secret"
        })

      stored = Repo.get!(EmailSettings, acme.id)
      refute stored.smtp_password_encrypted =~ "smtp secret"
      assert EmailSettings.smtp_password(stored) == "smtp secret"
      refute inspect(settings) =~ "smtp secret"

      # Clearing the host clears the rest.
      {:ok, settings} = Realms.update_email_settings(acme, %{smtp_host: nil})
      assert {settings.smtp_username, settings.smtp_password_encrypted} == {nil, nil}
    end

    test "are checked", %{acme: acme} do
      attrs = %{
        from_address: "not an address",
        from_name: "Acme\r\nBcc: everyone@example.com",
        smtp_host: "smtp..acme.test",
        smtp_port: 0
      }

      assert {:error, changeset} = Realms.update_email_settings(acme, attrs)

      assert %{from_address: [_], from_name: [_], smtp_host: [_], smtp_port: [_]} =
               errors_on(changeset)
    end

    test "take an SMTP server only when the server allows it" do
      changeset =
        EmailSettings.changeset(%EmailSettings{}, %{smtp_host: "smtp.acme.test"}, false)

      assert %{smtp_host: [_]} = errors_on(changeset)

      # The sender can still change, and a stored server can be cleared.
      stored = %EmailSettings{smtp_host: "smtp.acme.test", smtp_username: "acme"}
      assert EmailSettings.changeset(stored, %{from_name: "Acme"}, false).valid?

      changeset = EmailSettings.changeset(stored, %{smtp_host: nil}, false)
      assert changeset.valid?
      assert Ecto.Changeset.get_field(changeset, :smtp_username) == nil
    end
  end

  describe "transport" do
    @server %{
      delivery: :smtp,
      host: "smtp.id.test",
      port: 587,
      security: :starttls,
      username: nil,
      password: nil,
      timeout: 30_000,
      realm_servers: true
    }

    test "is the realm's SMTP server when it has one and the server allows it" do
      settings = %EmailSettings{
        smtp_host: "192.0.2.25",
        smtp_port: 465,
        smtp_security: :tls,
        smtp_username: "acme"
      }

      opts = Emails.transport(@server, settings)
      assert opts[:relay] == "192.0.2.25"
      assert opts[:ssl] == true
      assert opts[:auth] == :always
      assert opts[:sockopts][:verify] == :verify_peer
      # No SNI for an address.
      refute Keyword.has_key?(opts[:sockopts], :server_name_indication)

      assert Emails.transport(%{@server | realm_servers: false}, settings)[:relay] ==
               "smtp.id.test"
    end

    test "is the server's, with STARTTLS and a verified certificate" do
      opts = Emails.transport(@server, %EmailSettings{})

      assert opts[:adapter] == Swoosh.Adapters.SMTP
      assert opts[:tls] == :always
      assert opts[:auth] == :never
      assert opts[:no_mx_lookups] == true
      assert opts[:tls_options][:verify] == :verify_peer
      assert opts[:tls_options][:server_name_indication] == ~c"smtp.id.test"
    end

    test "is none without an SMTP server" do
      assert Emails.transport(%{@server | delivery: :none}, nil) == :none
    end
  end
end
