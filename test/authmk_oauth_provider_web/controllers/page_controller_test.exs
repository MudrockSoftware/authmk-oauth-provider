defmodule AuthmkOAuthProviderWeb.PageControllerTest do
  use AuthmkOAuthProviderWeb.ConnCase, async: true

  test "GET / renders the home page", %{conn: conn} do
    conn = get(conn, ~p"/")
    html = html_response(conn, 200)
    document = LazyHTML.from_document(html)

    assert LazyHTML.query(document, "#home") |> Enum.count() == 1
    assert LazyHTML.query(document, ~s(link[href^="/assets/css/app.css"])) |> Enum.count() == 1
  end
end
