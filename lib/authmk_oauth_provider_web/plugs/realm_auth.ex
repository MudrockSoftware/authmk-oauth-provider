defmodule AuthmkOAuthProviderWeb.Plugs.RealmAuth do
  @moduledoc """
  authmk's endpoints within a realm: `/realms/{realm}/auth/*` reaches
  `AuthmkOAuthProvider.Auth` at `/*`, with the realm (put on the conn by
  `AuthmkOAuthProviderWeb.Plugs.Realm`) as authmk's tenant.
  """

  @behaviour Plug

  @impl true
  def init(opts), do: opts

  @impl true
  def call(%Plug.Conn{path_params: %{"realm" => realm, "path" => path}} = conn, _opts) do
    %{conn | path_info: path, script_name: conn.script_name ++ ["realms", realm, "auth"]}
    |> AuthmkOAuthProvider.Auth.call([])
  end
end
