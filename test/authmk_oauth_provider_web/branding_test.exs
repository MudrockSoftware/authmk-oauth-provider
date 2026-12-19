defmodule AuthmkOAuthProviderWeb.BrandingTest do
  # A realm's logo and colours on its sign-in pages.
  use AuthmkOAuthProviderWeb.ConnCase, async: true

  import AuthmkOAuthProvider.RealmsFixtures

  alias AuthmkOAuthProvider.Realms

  setup do
    %{realm: realm_fixture(name: "acme", display_name: "Acme Corp")}
  end

  defp page(conn, path) do
    conn |> get(path) |> html_response(200) |> LazyHTML.from_document()
  end

  defp wrapper(document), do: LazyHTML.query(document, "[data-brand]")

  test "the mudrock theme when the realm sets nothing", %{conn: conn} do
    document = page(conn, "/realms/acme/login")

    assert Enum.empty?(wrapper(document))
    assert Enum.empty?(LazyHTML.query(document, "#realm-logo"))
  end

  test "the realm's logo and colours", %{conn: conn, realm: realm} do
    {:ok, _branding} =
      Realms.update_branding(realm, %{
        logo_url: "https://cdn.example.com/acme.svg",
        primary_color: "#0b5394"
      })

    for path <- ["/realms/acme/login", "/realms/acme/forgot-password"] do
      document = page(conn, path)

      assert [style] = document |> wrapper() |> LazyHTML.attribute("style")
      assert style =~ "--brand-primary: #0b5394;"

      logo = LazyHTML.query(document, "img#realm-logo")
      assert LazyHTML.attribute(logo, "src") == ["https://cdn.example.com/acme.svg"]
      assert LazyHTML.attribute(logo, "referrerpolicy") == ["no-referrer"]
    end
  end
end
