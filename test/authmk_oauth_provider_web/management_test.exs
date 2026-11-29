defmodule AuthmkOAuthProviderWeb.ManagementTest do
  use ExUnit.Case, async: true

  import Plug.Test

  alias AuthmkOAuthProviderWeb.Management

  defp get(path), do: conn(:get, path) |> Management.call(Management.init([]))

  test "/health/live answers while the VM is up" do
    conn = get("/health/live")
    assert conn.status == 200
    assert JSON.decode!(conn.resp_body) == %{"status" => "up"}
  end

  test "/health/ready checks the database and the endpoint" do
    conn = get("/health/ready")
    assert conn.status == 200

    assert JSON.decode!(conn.resp_body) == %{
             "status" => "up",
             "checks" => %{"database" => "up", "endpoint" => "up"}
           }
  end

  test "/metrics serves Prometheus metrics" do
    AuthmkOAuthProvider.Telemetry.token_issued(%{
      realm: "master",
      grant_type: "client_credentials"
    })

    conn = get("/metrics")
    assert conn.status == 200
    assert ["text/plain" <> _] = Plug.Conn.get_resp_header(conn, "content-type")
    assert conn.resp_body =~ "authmk_oauth_provider_tokens_issued_total"
  end

  test "other paths are not found" do
    assert get("/").status == 404
  end
end
