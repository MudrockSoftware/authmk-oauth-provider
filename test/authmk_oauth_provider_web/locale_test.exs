defmodule AuthmkOAuthProviderWeb.LocaleTest do
  # Choosing the language of a realm's sign-in pages.
  use AuthmkOAuthProviderWeb.ConnCase, async: true

  import AuthmkOAuthProvider.RealmsFixtures

  alias AuthmkOAuthProvider.Realms

  setup do
    %{realm: realm_fixture(name: "acme", display_name: "Acme Corp")}
  end

  defp page(conn, query \\ "") do
    conn = get(conn, "/realms/acme/login" <> query)
    {conn, conn |> html_response(200) |> LazyHTML.from_document()}
  end

  defp lang(document), do: document |> LazyHTML.query("html") |> LazyHTML.attribute("lang")

  defp heading(document), do: document |> LazyHTML.query("h1") |> LazyHTML.text()

  test "English by default, with a picker", %{conn: conn} do
    {conn, document} = page(conn)

    assert lang(document) == ["en-GB"]
    assert heading(document) =~ "Sign in"
    assert LazyHTML.query(document, "#locale-picker a#locale-tr") |> Enum.count() == 1
    assert LazyHTML.query(document, "#locale-en[aria-current]") |> Enum.count() == 1
    refute Map.has_key?(conn.resp_cookies, "locale")
  end

  test "the picker's choice is shown and remembered", %{conn: conn} do
    {conn, document} = page(conn, "?locale=tr&client_id=crm")

    assert lang(document) == ["tr"]
    assert heading(document) =~ "Oturum aç"
    assert %{value: "tr", http_only: true, same_site: "Lax"} = conn.resp_cookies["locale"]

    [href] = document |> LazyHTML.query("#locale-en") |> LazyHTML.attribute("href")
    assert %URI{path: "/realms/acme/login", query: query} = URI.parse(href)
    assert URI.decode_query(query) == %{"client_id" => "crm", "locale" => "en"}

    {_conn, document} = conn |> recycle() |> page()
    assert lang(document) == ["tr"]
  end

  test "an unsupported choice is ignored and not remembered", %{conn: conn} do
    {conn, document} = page(conn, "?locale=de")

    assert lang(document) == ["en-GB"]
    refute Map.has_key?(conn.resp_cookies, "locale")
  end

  test "ui_locales comes before the cookie and Accept-Language", %{conn: conn} do
    {_conn, document} =
      conn
      |> put_req_cookie("locale", "en")
      |> put_req_header("accept-language", "en")
      |> page("?ui_locales=de%20tr")

    assert lang(document) == ["tr"]
  end

  test "Accept-Language picks a supported language", %{conn: conn} do
    {_conn, document} =
      conn |> put_req_header("accept-language", "de-DE, tr-TR;q=0.9, en;q=0.5") |> page()

    assert lang(document) == ["tr"]
  end

  test "the realm's settings decide what is offered", %{conn: conn, realm: realm} do
    {:ok, _settings} =
      Realms.update_localization_settings(realm, %{
        default_locale: "tr",
        supported_locales: ["tr"]
      })

    {_conn, document} = conn |> put_req_header("accept-language", "en") |> page("?locale=en")

    assert lang(document) == ["tr"]
    assert Enum.empty?(LazyHTML.query(document, "#locale-picker"))
  end

  test "realm localisation settings are validated", %{realm: realm} do
    assert Realms.localization_settings(realm).default_locale == "en"

    assert {:error, changeset} =
             Realms.update_localization_settings(realm, %{supported_locales: ["en", "xx"]})

    assert changeset.errors[:supported_locales]

    assert {:error, changeset} =
             Realms.update_localization_settings(realm, %{
               default_locale: "tr",
               supported_locales: ["en"]
             })

    assert changeset.errors[:default_locale]
  end
end
