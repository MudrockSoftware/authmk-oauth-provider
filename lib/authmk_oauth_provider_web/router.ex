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

  # A realm's sign-in pages, where the OAuth provider sends people. Their
  # forms post to authmk (below), which checks their origin.
  scope "/realms/:realm", AuthmkOAuthProviderWeb do
    pipe_through [:browser, :realm]

    get "/login", LoginController, :new
    get "/login/continue", LoginController, :continue
    get "/login/two-factor", LoginController, :two_factor
    get "/login/email-link", LoginController, :email_link
    get "/login/email-code", LoginController, :email_code
    post "/login/email-code", LoginController, :email_code_submit
    get "/consent", LoginController, :consent
    get "/logout", LoginController, :logout
    get "/register", LoginController, :register
    get "/forgot-password", LoginController, :forgot_password
    get "/reset-password", LoginController, :reset_password

    # The signed-in member's own two-factor authentication.
    get "/account", AccountController, :show
    post "/account/profile", AccountController, :update_profile
    post "/account/leave", AccountController, :leave
    post "/account/sessions/end", AccountController, :end_session
    post "/account/apps/revoke", AccountController, :revoke_app
    get "/account/two-factor", AccountController, :two_factor
    post "/account/two-factor", AccountController, :enable_two_factor
    post "/account/two-factor/confirm", AccountController, :confirm_two_factor
    post "/account/two-factor/backup-codes", AccountController, :backup_codes
    get "/account/passkeys", AccountController, :passkeys
  end

  # authmk within a realm (the realm is its tenant). It checks origins and
  # handles its own cookies and CSRF.
  scope "/realms/:realm", AuthmkOAuthProviderWeb.Plugs do
    pipe_through :realm

    match :*, "/auth/*path", RealmAuth, []

    # The OAuth provider at its compatible paths, and discovery.
    match :*, "/protocol/openid-connect/*path", OpenIDConnect, :protocol
    get "/.well-known/:document", OpenIDConnect, :well_known
    post "/clients-registrations/openid-connect", OpenIDConnect, :registration
  end

  # Discovery where RFC 8414 puts it for an issuer with a path.
  # The admin console: admins of the master realm, signed in through it
  # (AuthmkOAuthProviderWeb.AdminAuth).
  scope "/admin", AuthmkOAuthProviderWeb.Admin do
    pipe_through :browser

    live_session :admin,
      session: {Authmk.LiveView, :session, [AuthmkOAuthProvider.Auth]},
      on_mount: [
        {AuthmkOAuthProviderWeb.AdminAuth, :repo},
        {Authmk.LiveView, {:current_user, AuthmkOAuthProvider.Auth}},
        {AuthmkOAuthProviderWeb.AdminAuth, :require_admin},
        {AuthmkOAuthProviderWeb.Admin.Console, :realm}
      ] do
      live "/", RealmsLive
      live "/realms/:realm", RealmLive
      live "/realms/:realm/security", PoliciesLive
      live "/realms/:realm/users", UsersLive
      live "/realms/:realm/users/:id", UserLive
      live "/realms/:realm/groups", GroupsLive
      live "/realms/:realm/roles", RolesLive
      live "/realms/:realm/clients", ClientsLive
      live "/realms/:realm/clients/:client_id", ClientLive
      live "/realms/:realm/mappers", MappersLive, :index
      live "/realms/:realm/sessions", SessionsLive
      live "/realms/:realm/events", EventsLive
    end
  end

  scope "/.well-known/:document/realms/:realm", AuthmkOAuthProviderWeb.Plugs do
    pipe_through :realm

    get "/", OpenIDConnect, :well_known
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
