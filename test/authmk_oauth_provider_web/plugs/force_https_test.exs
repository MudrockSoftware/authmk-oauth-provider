defmodule AuthmkOAuthProviderWeb.Plugs.ForceHTTPSTest do
  use ExUnit.Case, async: true

  import Plug.Conn
  import Plug.Test

  alias AuthmkOAuthProviderWeb.Plugs.ForceHTTPS

  test "redirects to the public URL's host and sends HSTS over HTTPS" do
    conn =
      conn(:get, "http://attacker.example/path?x=1")
      |> ForceHTTPS.call(public_url: "https://id.example.com")

    assert conn.halted
    assert conn.status == 301
    assert get_resp_header(conn, "location") == ["https://id.example.com/path?x=1"]

    conn =
      conn(:get, "https://id.example.com/")
      |> ForceHTTPS.call(public_url: "https://id.example.com:8443")

    refute conn.halted
    assert [hsts] = get_resp_header(conn, "strict-transport-security")
    assert hsts =~ "max-age=31536000"
  end

  test "does nothing for an http public URL" do
    conn = conn(:get, "http://localhost/") |> ForceHTTPS.call(public_url: "http://localhost:4000")
    refute conn.halted
    assert get_resp_header(conn, "strict-transport-security") == []
  end
end
