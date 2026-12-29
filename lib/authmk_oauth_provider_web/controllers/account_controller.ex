defmodule AuthmkOAuthProviderWeb.AccountController do
  @moduledoc """
  A realm member's account pages: their details, password, sessions, and
  apps (`show`), and their own two-factor authentication (turning it on with an
  authenticator app, new backup codes, and turning it off) and passkeys. Server-rendered
  forms, so they work without JavaScript, like the sign-in pages.

  The authenticator's key and the backup codes come in authmk's response
  bodies, which a form posting straight to authmk can't show, so turning
  2FA on and new backup codes go through this controller
  (`Authmk.run/4`). These forms carry a CSRF token, and authmk checks
  their origin too. Turning 2FA off posts straight to authmk.

  Only for someone signed in through this realm: anyone else is sent to
  its sign-in page. 2FA is the user's, not the realm's: users are
  server-wide, so it applies wherever they sign in.
  """

  use AuthmkOAuthProviderWeb, :controller

  alias AuthmkOAuthProvider.{Auth, Consents}
  alias AuthmkOAuthProvider.Realms.{Members, Profile, Sessions}

  plug Authmk.Plug.FetchSession, auth: AuthmkOAuthProvider.Auth
  plug :put_layout, false
  plug AuthmkOAuthProviderWeb.Plugs.RealmPage
  plug AuthmkOAuthProviderWeb.Plugs.Locale
  plug :require_realm_session

  @doc """
  GET /realms/:realm/account: the member's account: their name, password,
  sign-in security, sessions in the realm, and the apps they let in.
  The name and password forms post straight to authmk; the realm's profile
  attributes come here (`update_profile/2`).
  """
  def show(conn, params) do
    render_show(conn,
      notice: account_notice(params),
      error: error_message(params["error"])
    )
  end

  @doc """
  POST /realms/:realm/account/profile: the member's values of the realm's
  profile attributes, those the account console may change. Multivalued
  ones come one per line.
  """
  def update_profile(conn, params) do
    realm = conn.assigns.realm
    attributes = account_attributes(realm)
    given = profile_params(attributes, params["attributes"])

    case Profile.put(realm, conn.assigns.current_user.id, :account, given) do
      {:ok, _values} ->
        redirect(conn, to: account_path(conn, profile_saved: true))

      {:error, errors} when is_map(errors) ->
        conn
        |> put_status(:unprocessable_entity)
        |> render_show(
          notice: nil,
          error: gettext("Some of your profile isn't right. See below."),
          profile_values:
            Profile.values(realm, conn.assigns.current_user.id)
            |> Map.merge(Map.new(given, fn {name, value} -> {name, List.wrap(value)} end)),
          profile_errors: errors
        )

      # Removed from the realm meanwhile.
      {:error, :not_member} ->
        redirect(conn, to: "/realms/#{realm.name}/login")
    end
  end

  @doc """
  POST /realms/:realm/account/leave: the member leaves the realm, with
  their profile values, roles, groups, sessions, and app access there. The
  user stays, and stays in their other realms; deleting the user is for
  admins. A realm's last owner can't leave.
  """
  def leave(conn, %{"confirm" => "true"}) do
    realm = conn.assigns.realm
    user = conn.assigns.current_user
    apps = Consents.list(realm, user.id)

    case Members.remove(realm, user.id) do
      {:ok, _member} ->
        Enum.each(apps, &(:ok = Consents.revoke(realm, user.id, &1.client_id)))
        :ok = Sessions.revoke_user(realm, user.id)
        redirect(conn, to: "/realms/#{realm.name}/login?left=true")

      {:error, _error} ->
        redirect(conn, to: account_path(conn, error: "cannot_leave"))
    end
  end

  def leave(conn, _params), do: redirect(conn, to: account_path(conn, error: "confirm_leave"))

  defp render_show(conn, assigns) do
    realm = conn.assigns.realm
    user = conn.assigns.current_user
    sessions = Sessions.list(realm, user_id: user.id)

    render(
      conn,
      :show,
      [
        page_title: gettext("Your account"),
        user: user,
        sessions: sessions,
        devices: Sessions.devices(sessions),
        current_session_id: conn.assigns.current_session.id,
        apps: Consents.list(realm, user.id),
        attributes: account_attributes(realm),
        profile_values: Profile.values(realm, user.id),
        profile_errors: %{},
        page_path: account_path(conn)
      ]
      |> Keyword.merge(assigns)
    )
  end

  defp account_attributes(realm),
    do: Enum.reject(Profile.attributes(realm), &(&1.account == :hidden))

  # Only the attributes the member may change; text areas split in lines.
  defp profile_params(attributes, %{} = given) do
    for %{account: permission} = attribute <- attributes,
        permission in [:optional, :required],
        value = given[attribute.name],
        is_binary(value),
        into: %{} do
      value = if attribute.multivalued, do: String.split(value, ~r/\R/), else: value
      {attribute.name, value}
    end
  end

  defp profile_params(_attributes, _given), do: %{}

  @doc "POST /realms/:realm/account/sessions/end: ends one of the member's sessions in the realm."
  def end_session(conn, %{"session_id" => id}) do
    realm = conn.assigns.realm
    user = conn.assigns.current_user

    if Enum.any?(Sessions.list(realm, user_id: user.id), &(&1.id == id)),
      do: :ok = Sessions.revoke(realm, id)

    redirect(conn, to: account_path(conn, session_ended: true))
  end

  @doc "POST /realms/:realm/account/apps/revoke: takes back the member's consent to an app."
  def revoke_app(conn, %{"client_id" => client_id}) when is_binary(client_id) do
    :ok = Consents.revoke(conn.assigns.realm, conn.assigns.current_user.id, client_id)
    redirect(conn, to: account_path(conn, app_revoked: true))
  end

  @doc "GET /realms/:realm/account/two-factor: whether 2FA is on, and the forms to change it."
  def two_factor(conn, params) do
    render(conn, :two_factor,
      page_title: gettext("Two-factor authentication"),
      enabled?: Map.get(conn.assigns.current_user, :two_factor_enabled) == true,
      notice: notice(params),
      error: error_message(params["error"]),
      page_path: page_path(conn),
      passkeys_path: "/realms/#{conn.assigns.realm.name}/account/passkeys"
    )
  end

  @doc """
  POST /realms/:realm/account/two-factor: with the password, a new key for
  an authenticator app and backup codes. 2FA is on once a code from the
  app confirms it (`confirm_two_factor/2`).
  """
  def enable_two_factor(conn, params) do
    case Authmk.run(Auth, conn, :enable_two_factor, %{"password" => string(params["password"])}) do
      {:ok, %{totp_uri: uri, backup_codes: codes}, conn} -> render_setup(conn, uri, codes, nil)
      {:error, error, conn} -> redirect_error(conn, error)
    end
  end

  @doc """
  POST /realms/:realm/account/two-factor/confirm: a code from the
  authenticator app turns 2FA on. A wrong one shows the same key and codes
  again: they come back from the form, only to show them; authmk checks
  the code against the key it stored.
  """
  def confirm_two_factor(conn, params) do
    case Authmk.run(Auth, conn, :verify_totp, %{"code" => string(params["code"])}) do
      {:ok, _body, conn} ->
        redirect(conn, to: page_path(conn, enabled: true))

      {:error, %Authmk.Error{code: :invalid_two_factor_code}, conn} ->
        render_setup(
          conn,
          string(params["totp_uri"]),
          backup_codes(params["backup_codes"]),
          gettext("That code isn't right, or it has expired. Try again.")
        )

      {:error, error, conn} ->
        redirect_error(conn, error)
    end
  end

  @doc "POST /realms/:realm/account/two-factor/backup-codes: new backup codes, with the password."
  def backup_codes(conn, params) do
    case Authmk.run(Auth, conn, :generate_backup_codes, %{
           "password" => string(params["password"])
         }) do
      {:ok, %{backup_codes: codes}, conn} ->
        render(conn, :backup_codes,
          page_title: gettext("New backup codes"),
          backup_codes: codes,
          page_path: page_path(conn)
        )

      {:error, error, conn} ->
        redirect_error(conn, error)
    end
  end

  @doc """
  GET /realms/:realm/account/passkeys: the member's passkeys, where the
  realm allows them. Adding one needs JavaScript (WebAuthn); renaming and
  removing post straight to authmk.
  """
  def passkeys(conn, params) do
    realm = conn.assigns.realm

    if conn.assigns.login_settings.passkeys do
      case Authmk.run(Auth, conn, :list_passkeys) do
        {:ok, passkeys, conn} ->
          render(conn, :passkeys,
            page_title: gettext("Passkeys"),
            passkeys: Enum.sort_by(passkeys, & &1.inserted_at, DateTime),
            notice: passkey_notice(params),
            error: error_message(params["error"]),
            page_path: "/realms/#{realm.name}/account/passkeys"
          )

        {:error, error, conn} ->
          redirect_error(conn, error)
      end
    else
      redirect(conn, to: page_path(conn))
    end
  end

  defp passkey_notice(%{"added" => "true"}), do: gettext("Your passkey is added.")
  defp passkey_notice(%{"renamed" => "true"}), do: gettext("Your passkey is renamed.")
  defp passkey_notice(%{"removed" => "true"}), do: gettext("Your passkey is removed.")
  defp passkey_notice(_params), do: nil

  defp render_setup(conn, uri, codes, error) when is_binary(uri) do
    render(conn, :two_factor_setup,
      page_title: gettext("Set up two-factor authentication"),
      totp_uri: uri,
      secret: secret(uri),
      qr_code: qr_code(uri),
      backup_codes: codes,
      error: error,
      page_path: page_path(conn)
    )
  end

  defp render_setup(conn, nil, _codes, _error), do: redirect(conn, to: page_path(conn))

  defp redirect_error(conn, %Authmk.Error{code: code}),
    do: redirect(conn, to: page_path(conn, error: code))

  defp require_realm_session(conn, _opts) do
    realm = conn.assigns.realm

    with %{} = session <- conn.assigns.current_session,
         %{} <- Sessions.current(realm, session) do
      conn
    else
      _none -> conn |> redirect(to: "/realms/#{realm.name}/login") |> halt()
    end
  end

  defp account_path(conn, query \\ []) do
    base = "/realms/#{conn.assigns.realm.name}/account"
    if query == [], do: base, else: base <> "?" <> URI.encode_query(query)
  end

  defp account_notice(%{"saved" => "true"}), do: gettext("Your details are saved.")
  defp account_notice(%{"profile_saved" => "true"}), do: gettext("Your profile is saved.")

  defp account_notice(%{"email_change" => "sent"}),
    do:
      gettext(
        "Check your email. If your address is verified, approve the change from it first; then confirm the new address from the link sent to it."
      )

  defp account_notice(%{"email_changed" => "true"}), do: gettext("Your email address is changed.")
  defp account_notice(%{"password_changed" => "true"}), do: gettext("Your password is changed.")
  defp account_notice(%{"session_ended" => "true"}), do: gettext("That session is signed out.")

  defp account_notice(%{"app_revoked" => "true"}),
    do: gettext("That app no longer has access. It will ask again next time.")

  defp account_notice(_params), do: nil

  defp page_path(conn, query \\ []) do
    base = "/realms/#{conn.assigns.realm.name}/account/two-factor"
    if query == [], do: base, else: base <> "?" <> URI.encode_query(query)
  end

  # The key in the authenticator URI, in groups of four for typing it in.
  defp secret(uri) do
    with %URI{query: query} when is_binary(query) <- URI.parse(uri),
         %{"secret" => secret} <- URI.decode_query(query) do
      secret |> String.graphemes() |> Enum.chunk_every(4) |> Enum.map_join(" ", &Enum.join/1)
    else
      _none -> nil
    end
  end

  # Dark on light whatever the theme: scanners need the contrast.
  defp qr_code(uri) do
    uri
    |> EQRCode.encode()
    |> EQRCode.svg(viewbox: true, color: "#000", background_color: "#FFF")
  end

  defp backup_codes(codes) when is_list(codes),
    do: codes |> Enum.filter(&is_binary/1) |> Enum.take(50)

  defp backup_codes(_codes), do: []

  defp string(value) when is_binary(value) and value != "", do: value
  defp string(_value), do: nil

  defp notice(%{"enabled" => "true"}), do: gettext("Two-factor authentication is on.")
  defp notice(%{"disabled" => "true"}), do: gettext("Two-factor authentication is off.")
  defp notice(_params), do: nil

  defp error_message(nil), do: nil

  defp error_message("invalid_password"),
    do: gettext("That password isn't right. Try again.")

  defp error_message("two_factor_already_enabled"),
    do: gettext("Two-factor authentication is already on.")

  defp error_message("two_factor_not_enabled"),
    do: gettext("Two-factor authentication isn't set up. Set it up first.")

  defp error_message("invalid_email"), do: gettext("That email address isn't valid.")

  defp error_message("cannot_leave"),
    do:
      gettext(
        "You can't leave this realm: you're its last owner. Make someone else an owner first."
      )

  defp error_message("confirm_leave"),
    do: gettext("Tick the box to confirm that you want to leave this realm.")

  defp error_message("passkey_not_found"), do: gettext("That passkey isn't on your account.")

  defp error_message("password_too_short"), do: gettext("That password is too short.")
  defp error_message("password_too_long"), do: gettext("That password is too long.")

  defp error_message("password_recently_used"),
    do: gettext("Choose a password you haven't used recently.")

  defp error_message(code)
       when code in ~w(password_too_weak password_is_username password_is_email),
       do:
         gettext(
           "That password doesn't meet this realm's rules. Try a longer, less guessable one."
         )

  defp error_message(code) when is_binary(code) do
    Authmk.Error.message_for(code) || gettext("Something went wrong. Please try again.")
  end

  defp error_message(_code), do: nil
end
