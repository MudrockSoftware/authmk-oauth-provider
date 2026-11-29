defmodule AuthmkOAuthProviderWeb.Router do
  use AuthmkOAuthProviderWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {AuthmkOAuthProviderWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  pipeline :realm do
    plug AuthmkOAuthProviderWeb.Plugs.Realm
  end

  scope "/", AuthmkOAuthProviderWeb do
    pipe_through :browser

    get "/", PageController, :home
  end

  # authmk within a realm (the realm is its tenant). It checks origins and
  # handles its own cookies and CSRF.
  scope "/realms/:realm" do
    pipe_through :realm

    match :*, "/auth/*path", AuthmkOAuthProviderWeb.Plugs.RealmAuth, []
  end

  # authmk without a realm: links that aren't about one (email
  # verification, password reset). Signing in needs a realm.
  forward "/auth", AuthmkOAuthProvider.Auth

  # Other scopes may use custom stacks.
  # scope "/api", AuthmkOAuthProviderWeb do
  #   pipe_through :api
  # end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:authmk_oauth_provider, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: AuthmkOAuthProviderWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end
end
