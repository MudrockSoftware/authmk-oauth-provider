defmodule AuthmkOAuthProviderWeb.ConnCase do
  @moduledoc """
  This module defines the test case to be used by
  tests that require setting up a connection.

  Such tests rely on `Phoenix.ConnTest` and also
  import other functionality to make it easier
  to build common data structures and query the data layer.

  Each test gets its own migrated SQLite database (see
  `AuthmkOAuthProvider.DataCase`).
  """

  use ExUnit.CaseTemplate

  using do
    quote do
      # The default endpoint for testing
      @endpoint AuthmkOAuthProviderWeb.Endpoint

      use AuthmkOAuthProviderWeb, :verified_routes

      # Import conveniences for testing with connections
      import Plug.Conn
      import Phoenix.ConnTest
      import AuthmkOAuthProviderWeb.ConnCase
    end
  end

  setup tags do
    %{repo: repo} = AuthmkOAuthProvider.DataCase.setup_database(tags)
    {:ok, conn: Phoenix.ConnTest.build_conn(), repo: repo}
  end
end
