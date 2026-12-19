defmodule AuthmkOAuthProviderWeb.LoginController do
  @moduledoc """
  A realm's sign-in pages, which the OAuth provider sends people to
  (`AuthmkOAuthProvider.Realms.Resolver`): sign-in, continue, consent, and
  sign-out confirmation; and registration, forgot password, and reset
  password, where the realm allows them (`Realms.LoginSettings`).

  They are plain HTML forms posting straight to authmk's endpoints within
  the realm (`/realms/{realm}/auth/...`) with `authmk_redirect`, so they
  work without JavaScript: authmk answers a form post with a redirect,
  back here with `?error=<code>` when something is wrong. authmk checks
  the forms' origin, so they carry no CSRF token. The requests they carry
  on (`oauth_query`, `logout_query`) are signed by authmk and expire.
  """

  use AuthmkOAuthProviderWeb, :controller

  alias Authmk.Plugins.OAuthProvider
  alias AuthmkOAuthProvider.{Auth, Realms}
  alias AuthmkOAuthProvider.Realms.{Profile, Realm, Resolver, Sessions}

  plug Authmk.Plug.FetchSession, auth: AuthmkOAuthProvider.Auth
  plug :put_layout, false
  plug :realm_assigns
  plug AuthmkOAuthProviderWeb.Plugs.Locale

  @two_factor_paths %{
    "totp" => "/two-factor/verify-totp",
    "backup_code" => "/two-factor/verify-backup-code"
  }

  @doc "GET /realms/:realm/login: sign in, then carry on with the request (if any)."
  def new(conn, params) do
    realm = conn.assigns.realm
    oauth_query = string(params["oauth_query"])
    method = if params["method"] == "username", do: "username", else: "email"

    render(conn, :new,
      page_title: gettext("Sign in"),
      oauth_query: oauth_query,
      client: client(realm, params["client_id"]),
      client_id: params["client_id"],
      method: method,
      error: error_message(params["error"]),
      notice: notice(params),
      settings: conn.assigns.login_settings,
      remember_me: realm.remember_me,
      signed_in_user: if(is_nil(oauth_query), do: signed_in_user(conn, realm)),
      redirect_to: continue_path(realm, oauth_query),
      two_factor_to: page_path(realm, "/login/two-factor", oauth_query: oauth_query),
      error_to: page_path(realm, "/login", oauth_query: oauth_query, method: method)
    )
  end

  @doc """
  GET /realms/:realm/login/two-factor: the second step of signing in, for
  users with 2FA on, after their password. An authenticator app's code, or
  one of their backup codes (`method=backup_code`).
  """
  def two_factor(conn, params) do
    realm = conn.assigns.realm
    oauth_query = string(params["oauth_query"])
    method = if params["method"] == "backup_code", do: "backup_code", else: "totp"
    error = params["error"]

    render(conn, :two_factor,
      page_title: gettext("Two-factor authentication"),
      oauth_query: oauth_query,
      method: method,
      # The step is over: start again from the password.
      restart?: error in ["two_factor_expired", "too_many_two_factor_attempts"],
      error: error_message(error),
      action: @two_factor_paths[method],
      redirect_to: continue_path(realm, oauth_query),
      error_to: page_path(realm, "/login/two-factor", oauth_query: oauth_query, method: method),
      login_path: page_path(realm, "/login", oauth_query: oauth_query),
      other_method_path:
        page_path(realm, "/login/two-factor",
          oauth_query: oauth_query,
          method: if(method == "totp", do: "backup_code", else: "totp")
        )
    )
  end

  @doc """
  GET /realms/:realm/login/continue: after signing in, the request goes on
  with a form post (submitted at once with JavaScript, by a click without).
  """
  def continue(conn, %{"oauth_query" => oauth_query}) when is_binary(oauth_query) do
    realm = conn.assigns.realm

    if signed_in_user(conn, realm) do
      render(conn, :continue,
        page_title: gettext("Continue"),
        oauth_query: oauth_query,
        error_to: page_path(realm, "/login", oauth_query: oauth_query)
      )
    else
      redirect(conn, to: page_path(realm, "/login", oauth_query: oauth_query))
    end
  end

  def continue(conn, _params), do: redirect(conn, to: page_path(conn.assigns.realm, "/login"))

  @doc "GET /realms/:realm/consent: what a client asks for, to allow or deny."
  def consent(conn, %{"oauth_query" => oauth_query} = params) when is_binary(oauth_query) do
    realm = conn.assigns.realm

    render(conn, :consent,
      page_title: gettext("Allow access"),
      oauth_query: oauth_query,
      client: client(realm, params["client_id"]),
      scopes: scope_descriptions(params["scope"]),
      error: error_message(params["error"]),
      error_to:
        page_path(realm, "/consent",
          oauth_query: oauth_query,
          client_id: params["client_id"],
          scope: params["scope"]
        )
    )
  end

  def consent(conn, _params), do: redirect(conn, to: page_path(conn.assigns.realm, "/login"))

  @doc "GET /realms/:realm/logout: confirm signing out, for a client without an ID token hint."
  def logout(conn, %{"logout_query" => logout_query} = params) when is_binary(logout_query) do
    realm = conn.assigns.realm

    render(conn, :logout,
      page_title: gettext("Sign out"),
      logout_query: logout_query,
      client: client(realm, params["client_id"]),
      error: error_message(params["error"]),
      error_to:
        page_path(realm, "/logout", logout_query: logout_query, client_id: params["client_id"])
    )
  end

  def logout(conn, _params), do: redirect(conn, to: page_path(conn.assigns.realm, "/login"))

  @doc "GET /realms/:realm/register: create an account, where the realm allows it."
  def register(conn, params) do
    realm = conn.assigns.realm

    if conn.assigns.login_settings.registration_allowed do
      oauth_query = string(params["oauth_query"])

      render(conn, :register,
        page_title: gettext("Create an account"),
        oauth_query: oauth_query,
        client_id: params["client_id"],
        attributes: Enum.reject(Profile.attributes(realm), &(&1.registration == :hidden)),
        check_email: params["error"] == "email_not_verified",
        error: if(params["error"] != "email_not_verified", do: error_message(params["error"])),
        redirect_to: continue_path(realm, oauth_query),
        error_to:
          page_path(realm, "/register", oauth_query: oauth_query, client_id: params["client_id"])
      )
    else
      redirect(conn, to: page_path(realm, "/login"))
    end
  end

  @doc "GET /realms/:realm/forgot-password: ask for a password reset link."
  def forgot_password(conn, params) do
    realm = conn.assigns.realm

    if conn.assigns.login_settings.reset_password_allowed do
      render(conn, :forgot_password,
        page_title: gettext("Forgot your password?"),
        sent: params["sent"] == "true",
        error: error_message(params["error"])
      )
    else
      redirect(conn, to: page_path(realm, "/login"))
    end
  end

  @doc """
  GET /realms/:realm/reset-password: choose a new password, from the
  emailed link (authmk sends it here with `token`, or `error`).
  """
  def reset_password(conn, params) do
    realm = conn.assigns.realm
    token = string(params["token"])

    cond do
      not conn.assigns.login_settings.reset_password_allowed ->
        redirect(conn, to: page_path(realm, "/login"))

      is_nil(token) or params["error"] == "invalid_token" ->
        render(conn, :reset_password,
          page_title: gettext("Choose a new password"),
          token: nil,
          error: nil
        )

      true ->
        render(conn, :reset_password,
          page_title: gettext("Choose a new password"),
          token: token,
          error: error_message(params["error"]),
          error_to: page_path(realm, "/reset-password", token: token)
        )
    end
  end

  defp realm_assigns(conn, _opts) do
    %Realm{} = realm = Resolver.realm(conn)

    conn
    |> assign(:realm, realm)
    |> assign(:login_settings, Realms.login_settings(realm))
    |> assign(:branding, Realms.branding(realm))
    |> assign(:realm_name, realm.display_name || realm.name)
    |> assign(:auth_path, "/realms/#{realm.name}/auth")
    # These pages hold signed requests: never cached, never framed.
    |> put_resp_header("cache-control", "no-store")
    |> put_resp_header("content-security-policy", "frame-ancestors 'none'")
  end

  # Signed in, with a live sign-in through this realm.
  defp signed_in_user(conn, realm) do
    with %{} = session <- conn.assigns.current_session,
         %{} <- Sessions.current(realm, session) do
      conn.assigns.current_user
    else
      _none -> nil
    end
  end

  defp client(_realm, client_id) when not is_binary(client_id), do: nil

  defp client(realm, client_id),
    do: OAuthProvider.public_client(Auth, client_id, tenant: realm.id)

  defp continue_path(realm, nil), do: page_path(realm, "/login")
  defp continue_path(realm, query), do: page_path(realm, "/login/continue", oauth_query: query)

  defp page_path(%Realm{name: name}, page, query \\ []) do
    query = Enum.reject(query, fn {_key, value} -> is_nil(value) end)
    base = "/realms/" <> name <> page
    if query == [], do: base, else: base <> "?" <> URI.encode_query(query)
  end

  defp string(value) when is_binary(value) and value != "", do: value
  defp string(_value), do: nil

  defp notice(%{"verified" => "true"}),
    do: gettext("Your email address is verified. You can sign in now.")

  defp notice(%{"reset" => "true"}),
    do: gettext("Your password is changed. Sign in with your new password.")

  defp notice(_params), do: nil

  defp error_message(nil), do: nil

  defp error_message("email_not_verified"),
    do:
      gettext(
        "Verify your email address first. We've sent you a link: open it, then sign in again."
      )

  defp error_message("invalid_two_factor_code"),
    do: gettext("That code isn't right, or it has expired. Try again.")

  defp error_message("two_factor_expired"),
    do: gettext("That took too long. Sign in again.")

  defp error_message("too_many_two_factor_attempts"),
    do: gettext("Too many wrong codes. Sign in again.")

  defp error_message("invalid_token"),
    do: gettext("That link has expired or was already used. Ask for a new one.")

  defp error_message("invalid_attributes"),
    do: gettext("Some of your details aren't valid. Check them and try again.")

  defp error_message(code) when is_binary(code) do
    Authmk.Error.message_for(code) ||
      gettext("Something went wrong. Please try again.")
  end

  defp error_message(_code), do: nil

  # What each scope lets a client see, for the consent page. Scopes that
  # reveal nothing about the user aren't listed.
  defp scope_descriptions(scope) when is_binary(scope) do
    scope
    |> String.split(" ", trim: true)
    |> Enum.uniq()
    |> Enum.flat_map(fn
      hidden when hidden in ~w(openid web-origins acr basic) -> []
      "profile" -> [{"profile", gettext("Your name and profile details")}]
      "email" -> [{"email", gettext("Your email address")}]
      "address" -> [{"address", gettext("Your postal address")}]
      "phone" -> [{"phone", gettext("Your phone number")}]
      "roles" -> [{"roles", gettext("Your roles")}]
      "offline_access" -> [{"offline_access", gettext("Access when you're not using it")}]
      other -> [{other, other}]
    end)
  end

  defp scope_descriptions(_scope), do: []
end
