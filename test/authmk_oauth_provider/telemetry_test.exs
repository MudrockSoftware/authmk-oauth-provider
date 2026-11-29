defmodule AuthmkOAuthProvider.TelemetryTest do
  use ExUnit.Case, async: true

  alias AuthmkOAuthProvider.Telemetry

  setup do
    %{ref: :telemetry_test.attach_event_handlers(self(), Telemetry.events())}
  end

  test "keeps only the listed metadata", %{ref: ref} do
    Telemetry.login(:failure, %{
      realm: "master",
      client_id: "app",
      method: :password,
      reason: :invalid_credentials,
      username: "alice",
      password: "hunter2"
    })

    assert_received {[:authmk_oauth_provider, :login, :stop], ^ref, %{count: 1}, metadata}

    assert metadata == %{
             realm: "master",
             client_id: "app",
             method: :password,
             result: :failure,
             reason: :invalid_credentials
           }
  end

  test "drops values that are not identifiers", %{ref: ref} do
    Telemetry.token_issued(%{realm: String.duplicate("r", 300), client_id: %{secret: "x"}})
    assert_received {[:authmk_oauth_provider, :token, :issued], ^ref, _, metadata}
    assert metadata == %{realm: nil, client_id: nil, grant_type: nil, token_type: nil}

    Telemetry.admin_change(%{realm: "master", resource_type: :client, operation: :create})
    assert_received {[:authmk_oauth_provider, :admin, :change], ^ref, _, %{operation: :create}}
  end
end
