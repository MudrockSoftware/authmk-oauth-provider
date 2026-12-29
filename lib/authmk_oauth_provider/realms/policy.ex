defmodule AuthmkOAuthProvider.Realms.Policy do
  @moduledoc """
  The realm rules, as authmk hooks on `AuthmkOAuthProvider.Auth`.

    * Signing in needs a realm (`/realms/{realm}/auth/...`), and only the
      realm's enabled members can. Anyone else fails as a wrong password
      does.
    * So does asking for a password reset link: a realm sends one only to
      its enabled members, and answers anyone else as it answers an
      unknown address.
    * Users locked out of the realm fail the same way; failures count
      towards the realm's lockout (`Realms.Lockouts`).
    * Passwords set through a realm follow its policy (`Realms.Passwords`),
      and every new password goes into the history.
    * Each sign-in through a realm starts a realm session
      (`Realms.Sessions`), and the realm's OAuth endpoints count a user as
      signed in only with a live one.
    * Self-service sign-up only where the realm allows registration
      (`Realms.LoginSettings`): the new user becomes a member, with the
      profile values the registration form sent (`Realms.Profile`,
      `:registration` context) and a password that meets the realm's
      policy.
    * In realms that verify email addresses, an unverified member isn't
      signed in (after registering, or with the right password later): a
      verification link is sent instead, and the answer is
      `email_not_verified`.
    * Password resets only where the realm allows them.
    * A client gets tokens only through the grants its settings allow
      (`AuthmkOAuthProvider.Clients.Settings`): bearer-only clients never
      do.
    * Signing in with a link or a code by email only where the realm
      allows it (`Realms.LoginSettings`), and only for its enabled members:
      anyone else gets the same answer, and no email. Codes by email only
      sign in.
    * Passkeys only where the realm allows them; adding, renaming, and
      removing them needs a live sign-in through the realm.
    * Each sign-in through a realm records the browser, and emails the
      member about one they haven't used, where the realm asks
      (`AuthmkOAuthProvider.LoginAlerts`).
    * Turning 2FA on or off and new backup codes need a live sign-in
      through the realm (its account page, `AccountController`).
    * Dynamic client registration follows the realm's
      `client_registration` (`Realms.OAuthSettings`): off, for its
      signed-in members, or open to anyone (public clients only).
  """

  alias Authmk.{Context, Credentials, Error, Store}
  alias AuthmkOAuthProvider.{Clients, Realms}
  alias AuthmkOAuthProvider.Clients.Settings

  alias AuthmkOAuthProvider.Realms.{
    Lockouts,
    Members,
    Passwords,
    Profile,
    Realm,
    Resolver,
    Sessions
  }

  @sign_in [:sign_in_email, :sign_in_username]

  # Endpoints that set a password, and the param holding it.
  @password_params %{
    change_password: :new_password,
    reset_password: :new_password,
    sign_up_email: :password
  }

  @sign_up [:sign_up_email]

  @reset_request [:request_password_reset]
  @reset [:request_password_reset, :reset_password]

  # Signing in with a link or a code by email: asking for one, and using it.
  @email_sign_in %{
    sign_in_magic_link: :magic_link,
    magic_link_verify: :magic_link,
    send_verification_otp: :email_code,
    sign_in_email_otp: :email_code
  }

  # Changes to the signed-in user's second factor and passkeys: only with a
  # live sign-in through the realm they go through, as its account pages
  # need.
  @two_factor_settings [
    :enable_two_factor,
    :disable_two_factor,
    :get_totp_uri,
    :generate_backup_codes,
    :view_backup_codes
  ]

  @passkey_settings [
    :passkey_register_options,
    :passkey_verify_registration,
    :list_passkeys,
    :update_passkey,
    :delete_passkey
  ]

  @passkey_sign_in [:passkey_authenticate_options, :passkey_verify_authentication]

  # The account page's own changes: only with a live sign-in through the
  # realm. (`change_password` also passes the realm's password policy.)
  @account_settings [:update_user, :change_email]

  # The OAuth endpoints that act for the signed-in user.
  @oauth_sign_in [:oauth2_authorize]
  @oauth_continue [:oauth2_continue, :oauth2_consent]

  @doc false
  def before_endpoint(endpoint, %Context{} = ctx) when endpoint in @sign_up do
    with %Realm{} = realm <- Resolver.context_realm(ctx),
         true <- Realms.login_settings(realm).registration_allowed,
         :ok <- registration_password(realm, ctx),
         :ok <- registration_attributes(realm, ctx) do
      {:cont, ctx}
    else
      {:error, error} -> {:halt, error}
      _closed -> {:halt, Error.new(:sign_up_disabled)}
    end
  end

  def before_endpoint(endpoint, %Context{} = ctx) when endpoint in @reset do
    case Resolver.context_realm(ctx) do
      nil ->
        {:halt, Error.custom(:realm_required, 404, "Ask through a realm")}

      realm ->
        if Realms.login_settings(realm).reset_password_allowed,
          do: reset(endpoint, realm, ctx),
          else: {:halt, reset_disabled()}
    end
  end

  def before_endpoint(endpoint, %Context{} = ctx) when endpoint in @sign_in do
    case Resolver.context_realm(ctx) do
      nil ->
        {:halt, Error.custom(:realm_required, 404, "Sign in through a realm")}

      realm ->
        user = sign_in_user(ctx, endpoint)

        if user && Lockouts.locked?(realm, user.id) do
          # As long as checking a password takes, so timing doesn't tell.
          ctx.config.password_hasher.no_user_verify()
          {:halt, Error.new(:invalid_credentials)}
        else
          {:cont, ctx}
        end
    end
  end

  def before_endpoint(endpoint, %Context{} = ctx) when is_map_key(@password_params, endpoint) do
    case Resolver.context_realm(ctx) do
      %Realm{} = realm -> password_hook(endpoint, realm, ctx)
      nil -> {:cont, ctx}
    end
  end

  def before_endpoint(endpoint, %Context{session: session} = ctx)
      when endpoint in @oauth_sign_in and not is_nil(session) do
    if live_realm_session?(ctx), do: {:cont, ctx}, else: {:cont, %{ctx | session: nil, user: nil}}
  end

  def before_endpoint(endpoint, %Context{} = ctx) when is_map_key(@email_sign_in, endpoint) do
    with %Realm{} = realm <- Resolver.context_realm(ctx),
         true <- Map.fetch!(Realms.login_settings(realm), @email_sign_in[endpoint]) do
      email_sign_in(endpoint, realm, ctx)
    else
      _off -> {:halt, Error.new(:feature_disabled)}
    end
  end

  def before_endpoint(endpoint, %Context{} = ctx)
      when endpoint in @passkey_sign_in or endpoint in @passkey_settings do
    with %Realm{} = realm <- Resolver.context_realm(ctx),
         true <- Realms.login_settings(realm).passkeys do
      cond do
        endpoint in @passkey_sign_in -> {:cont, ctx}
        live_realm_session?(ctx) -> {:cont, ctx}
        true -> {:halt, Error.new(:unauthorized)}
      end
    else
      _off -> {:halt, Error.new(:feature_disabled)}
    end
  end

  def before_endpoint(endpoint, %Context{} = ctx) when endpoint in @account_settings do
    if live_realm_session?(ctx), do: {:cont, ctx}, else: {:halt, Error.new(:unauthorized)}
  end

  def before_endpoint(endpoint, %Context{} = ctx) when endpoint in @two_factor_settings do
    if live_realm_session?(ctx), do: {:cont, ctx}, else: {:halt, Error.new(:unauthorized)}
  end

  def before_endpoint(endpoint, %Context{} = ctx) when endpoint in @oauth_continue do
    if live_realm_session?(ctx), do: {:cont, ctx}, else: {:halt, Error.new(:unauthorized)}
  end

  def before_endpoint(:oauth2_token, %Context{raw_params: params} = ctx) do
    with %Realm{} = realm <- Resolver.context_realm(ctx),
         grant when is_binary(grant) <- params["grant_type"],
         client_id when is_binary(client_id) <- token_client_id(ctx),
         %Settings{} = settings <- Clients.settings(realm.id, client_id),
         false <- grant in Settings.grants(settings) do
      {:respond,
       {:json, 400,
        %{error: "unauthorized_client", error_description: "This client can't use this grant"},
        ctx}}
    else
      _allowed -> {:cont, ctx}
    end
  end

  def before_endpoint(:oauth2_register, %Context{} = ctx) do
    case Resolver.context_realm(ctx) do
      nil -> {:halt, registration_closed()}
      realm -> registration(Realms.oauth_settings(realm).client_registration, ctx)
    end
  end

  def before_endpoint(_endpoint, ctx), do: {:cont, ctx}

  # A realm sends reset links to its enabled members only.
  # A link or a code goes only to the realm's enabled members; anyone else
  # gets the same answer, and no email. Codes by email only sign in here.
  defp email_sign_in(:sign_in_magic_link, realm, ctx) do
    if email_member?(realm, ctx),
      do: {:cont, ctx},
      else: answer_without_sending(ctx, %{status: true}, [:callback_url, :error_callback_url])
  end

  defp email_sign_in(:send_verification_otp, realm, ctx) do
    if email_member?(realm, ctx),
      do: {:cont, ctx},
      else: answer_without_sending(ctx, %{success: true}, [])
  end

  defp email_sign_in(_endpoint, _realm, ctx), do: {:cont, ctx}

  defp email_member?(realm, ctx) do
    user = sign_in_user(ctx, :sign_in_email)
    user != nil and Members.enabled_member?(realm.id, user.id)
  end

  # As the plugin answers, after the redirect checks it would have made.
  defp answer_without_sending(ctx, body, redirect_params) do
    redirect_params
    |> Enum.map(&Map.get(ctx.params, &1))
    |> Enum.find_value({:respond, {:ok, body, ctx}}, fn url ->
      case Authmk.Origin.check_redirect(ctx, url) do
        :ok -> nil
        {:error, error} -> {:halt, error}
      end
    end)
  end

  defp reset(endpoint, realm, ctx) when endpoint in @reset_request do
    user = sign_in_user(ctx, :sign_in_email)

    if user != nil and not Members.enabled_member?(realm.id, user.id),
      do: answer_as_unknown(ctx),
      else: {:cont, ctx}
  end

  defp reset(:reset_password, realm, ctx), do: password_hook(:reset_password, realm, ctx)

  defp reset_disabled,
    do: Error.custom(:reset_password_disabled, 403, "This realm doesn't reset passwords")

  defp registration_password(realm, ctx) do
    case ctx.params[:password] do
      password when is_binary(password) -> Passwords.check(realm, nil, password)
      _missing -> :ok
    end
  end

  # The profile values the registration form sent (attributes[name]),
  # checked before the user is made.
  defp registration_attributes(realm, ctx) do
    case Profile.validate(realm, :registration, registration_values(ctx)) do
      {:ok, _values} ->
        :ok

      {:error, errors} ->
        {:error,
         Error.custom(:invalid_attributes, 422, "Some profile details aren't valid", %{
           fields: errors
         })}
    end
  end

  defp registration_values(%Context{raw_params: %{"attributes" => attributes}})
       when is_map(attributes),
       do: attributes

  defp registration_values(_ctx), do: %{}

  defp registration(:open, ctx), do: {:cont, ctx}

  defp registration(:authenticated, ctx) do
    if live_realm_session?(ctx),
      do: {:cont, ctx},
      else: {:halt, Error.custom(:unauthorized, 401, "Sign in to register clients")}
  end

  defp registration(:off, _ctx), do: {:halt, registration_closed()}

  defp registration_closed,
    do: Error.custom(:registration_closed, 403, "This realm doesn't take client registrations")

  # The client a token request is from, as it names itself (authmk checks
  # its credentials): HTTP Basic, the body, or a signed assertion's issuer.
  defp token_client_id(%Context{conn: conn, raw_params: params}) do
    with nil <- basic_client_id(conn),
         nil <- params["client_id"] do
      assertion_issuer(params["client_assertion"])
    end
  end

  defp basic_client_id(nil), do: nil

  defp basic_client_id(conn) do
    with ["Basic " <> encoded] <- Plug.Conn.get_req_header(conn, "authorization"),
         {:ok, decoded} <- Base.decode64(String.trim(encoded)),
         [id, _secret] <- String.split(decoded, ":", parts: 2) do
      URI.decode_www_form(id)
    else
      _none -> nil
    end
  rescue
    ArgumentError -> nil
  end

  defp assertion_issuer(assertion) when is_binary(assertion) do
    case JOSE.JWT.peek_payload(assertion) do
      %JOSE.JWT{fields: %{"iss" => iss}} when is_binary(iss) -> iss
      _other -> nil
    end
  rescue
    _malformed -> nil
  end

  defp assertion_issuer(_assertion), do: nil

  # authmk's answer for an address it doesn't know.
  defp answer_as_unknown(ctx) do
    case Authmk.Origin.check_redirect(ctx, ctx.params.redirect_to) do
      :ok -> {:respond, {:ok, %{status: true}, ctx}}
      {:error, error} -> {:halt, error}
    end
  end

  defp password_hook(endpoint, realm, ctx) do
    password = Map.get(ctx.params, @password_params[endpoint])

    with true <- is_binary(password),
         {:error, error} <- Passwords.check(realm, password_user(endpoint, ctx), password) do
      {:halt, error}
    else
      _ok -> {:cont, ctx}
    end
  end

  defp live_realm_session?(%Context{session: nil}), do: false

  defp live_realm_session?(%Context{session: session} = ctx) do
    case Resolver.context_realm(ctx) do
      nil -> false
      realm -> Sessions.current(realm, session) != nil
    end
  end

  defp sign_in_user(ctx, :sign_in_email),
    do: Store.get_by(ctx, :user, email: Authmk.Email.normalize(ctx.params.email))

  defp sign_in_user(ctx, :sign_in_username) do
    opts = Context.plugin_opts(ctx, Authmk.Plugins.Username)
    Store.get_by(ctx, :user, username: opts[:normalizer].(ctx.params.username))
  end

  defp password_user(:change_password, ctx), do: ctx.user

  defp password_user(:reset_password, ctx) do
    with {:ok, %{"user_id" => user_id}} <-
           Authmk.Verification.peek(ctx, "reset-password", ctx.params.token),
         %{} = user <- Store.get_by(ctx, :user, id: user_id) do
      user
    else
      _invalid -> nil
    end
  end

  @doc false
  def after_endpoint(endpoint, %Context{} = ctx, result) when endpoint in @sign_in do
    with %Realm{} = realm <- Resolver.context_realm(ctx),
         %{} = user <- sign_in_user(ctx, endpoint) do
      case result do
        {:error, %Error{code: :invalid_credentials}} ->
          Lockouts.record_failure(realm, user.id)

        {:error, %Error{code: :invalid_credentials}, _ctx} ->
          Lockouts.record_failure(realm, user.id)

        {:ok, _body, _ctx} ->
          Lockouts.reset(realm, user.id)

        _other ->
          :ok
      end
    end

    result
  end

  def after_endpoint(endpoint, %Context{} = ctx, result) when endpoint in @sign_up do
    with %Realm{} = realm <- Resolver.context_realm(ctx),
         true <- unverified_result?(result),
         %{} = user <- sign_in_user(ctx, :sign_in_email) do
      send_verification(realm, ctx, user)
    end

    result
  end

  def after_endpoint(_endpoint, _ctx, result), do: result

  defp unverified_result?({:error, %Error{code: :email_not_verified}}), do: true
  defp unverified_result?({:error, %Error{code: :email_not_verified}, _ctx}), do: true
  defp unverified_result?(_result), do: false

  # The link comes back to the realm's sign-in page.
  defp send_verification(realm, ctx, user) do
    _ =
      Authmk.EmailVerification.send_verification(
        ctx,
        user,
        "/realms/#{realm.name}/login?verified=true"
      )

    :ok
  end

  # Authenticator apps show the realm the user turned 2FA on in
  # (`TwoFactor`'s `issuer`).
  @doc false
  @spec two_factor_issuer(Context.t()) :: String.t()
  def two_factor_issuer(%Context{} = ctx) do
    case Resolver.context_realm(ctx) do
      %Realm{} = realm -> realm.display_name || realm.name
      nil -> ctx.config.app_name
    end
  end

  # Runs once the password (or other credential) is right, before the
  # session is made, and before any second factor (Realms.SignInGate).
  @doc false
  def sign_in_challenge(user, remember_me, %Context{} = ctx) do
    case Resolver.context_realm(ctx) do
      nil ->
        {:cont, ctx}

      realm ->
        cond do
          not Members.enabled_member?(realm.id, user.id) ->
            {:error, Error.new(:invalid_credentials)}

          Realms.login_settings(realm).verify_email and not user.email_verified ->
            send_verification(realm, ctx, user)
            {:error, Error.new(:email_not_verified)}

          true ->
            continue_sign_in(remember_me, ctx)
        end
    end
  end

  # Kept as sign-in data, not in the context: when a second factor
  # finishes the sign-in, the session is made on a later request.
  defp continue_sign_in(remember_me, ctx) do
    # The browser's session so far (sign-in endpoints don't load it): its
    # realm sessions move to the new one.
    previous =
      case Authmk.Sessions.load(ctx).session do
        nil -> nil
        session -> %{"id" => session.id, "user_id" => session.user_id}
      end

    {:cont,
     ctx
     |> Context.put_sign_in_data("realm_remember_me", remember_me == true)
     |> Context.put_sign_in_data("previous_session", previous)}
  end

  defp previous_session(%{"previous_session" => %{"id" => id, "user_id" => user_id}}),
    do: %{id: id, user_id: user_id}

  defp previous_session(_data), do: nil

  @doc false
  def database_hook(:before_create, :session, data, %Context{conn: conn} = ctx)
      when not is_nil(conn) do
    # Sessions made by requests come from sign-ins through a realm; the
    # server's own code (conn: nil) may make others. A new account in a
    # realm that verifies emails waits for its link.
    case Resolver.context_realm(ctx) do
      nil ->
        {:error, Error.custom(:realm_required, 404, "Sign in through a realm")}

      realm ->
        cond do
          # Whatever made the session (a password, a second factor, ...):
          # only the realm's enabled members get one.
          not Members.enabled_member?(realm.id, data.user_id) ->
            {:error, Error.new(:invalid_credentials)}

          (ctx.endpoint && ctx.endpoint.name in @sign_up) and
              Realms.login_settings(realm).verify_email ->
            {:error, Error.new(:email_not_verified)}

          true ->
            {:ok, data}
        end
    end
  end

  # Registering through a realm makes the user its member, with the
  # profile values the form sent (checked in before_endpoint).
  def database_hook(:after_create, :user, user, %Context{endpoint: %{name: name}} = ctx)
      when name in @sign_up do
    case Resolver.context_realm(ctx) do
      nil ->
        :ok

      realm ->
        {:ok, _member} = Members.add(realm, user.id)
        {:ok, _values} = Profile.put(realm, user.id, :registration, registration_values(ctx))
        :ok
    end
  end

  def database_hook(:after_create, :session, session, %Context{} = ctx) do
    case Resolver.context_realm(ctx) do
      nil ->
        :ok

      realm ->
        data = Context.sign_in_data(ctx)
        remember_me = data["realm_remember_me"] == true
        :ok = Sessions.record(realm.id, session, remember_me, previous_session(data))
        AuthmkOAuthProvider.LoginAlerts.signed_in(realm, session, ctx)
    end
  end

  def database_hook(event, :account, account, _ctx)
      when event in [:after_create, :after_update] do
    if account.provider_id == Credentials.provider_id() and is_binary(account.password),
      do: Passwords.remember(account.user_id, account.password)

    :ok
  end

  def database_hook(event, _model, data, _ctx) when event in [:before_create, :before_update],
    do: {:ok, data}

  def database_hook(:before_delete, _model, record, _ctx), do: {:ok, record}
  def database_hook(_event, _model, _record, _ctx), do: :ok
end
