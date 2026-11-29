defmodule AuthmkOAuthProviderWeb.Plugs.TrustedProxiesTest do
  use ExUnit.Case, async: true

  import Plug.Conn
  import Plug.Test

  alias AuthmkOAuthProvider.CIDR
  alias AuthmkOAuthProviderWeb.Plugs.TrustedProxies

  @trusted Enum.map(["10.0.0.0/8", "::1"], &elem(CIDR.parse(&1), 1))

  defp request(peer, headers) do
    conn = conn(:get, "/")
    # Kept as given: a header may appear more than once.
    conn = %{conn | remote_ip: peer, req_headers: conn.req_headers ++ headers}
    TrustedProxies.call(conn, trusted: @trusted)
  end

  test "believes the headers from a trusted proxy" do
    conn =
      request({10, 0, 0, 5}, [
        {"x-forwarded-for", "198.51.100.7, 10.0.0.9"},
        {"x-forwarded-proto", "https"},
        {"x-forwarded-host", "id.example.com:8443"},
        {"x-forwarded-port", "8443"}
      ])

    assert conn.remote_ip == {198, 51, 100, 7}
    assert conn.scheme == :https
    assert conn.host == "id.example.com"
    assert conn.port == 8443
  end

  test "skips trusted proxies from the right, and does not believe the client's own entries" do
    conn = request({10, 0, 0, 5}, [{"x-forwarded-for", "1.2.3.4, 203.0.113.9, 10.1.1.1"}])
    assert conn.remote_ip == {203, 0, 113, 9}

    conn =
      request({10, 0, 0, 5}, [{"x-forwarded-for", "10.0.0.7"}, {"x-forwarded-for", "10.0.0.8"}])

    assert conn.remote_ip == {10, 0, 0, 7}
  end

  test "ignores bad values" do
    conn =
      request({0, 0, 0, 0, 0, 0, 0, 1}, [
        {"x-forwarded-for", "not-an-ip"},
        {"x-forwarded-proto", "gopher"},
        {"x-forwarded-host", "evil.example/path"},
        {"x-forwarded-port", "99999"}
      ])

    assert conn.remote_ip == {0, 0, 0, 0, 0, 0, 0, 1}
    assert conn.scheme == :http
    assert conn.host == "www.example.com"
    assert conn.port == 80
  end

  test "removes the headers from anyone else" do
    conn =
      request({203, 0, 113, 1}, [
        {"x-forwarded-for", "1.2.3.4"},
        {"x-forwarded-proto", "https"},
        {"x-other", "kept"}
      ])

    assert conn.remote_ip == {203, 0, 113, 1}
    assert conn.scheme == :http
    assert get_req_header(conn, "x-forwarded-for") == []
    assert get_req_header(conn, "x-forwarded-proto") == []
    assert get_req_header(conn, "x-other") == ["kept"]
  end
end
