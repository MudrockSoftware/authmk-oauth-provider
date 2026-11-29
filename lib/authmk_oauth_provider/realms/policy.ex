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
    * Self-service sign-up is closed until realms have registration
      settings.
  """

  alias Authmk.{Context, Credentials, Error, Store}
  alias AuthmkOAuthProvider.Realms.{Lockouts, Members, Passwords, Realm, Resolver, Sessions}

  @sign_in [:sign_in_email, :sign_in_username]

  # Endpoints that set a password, and the param holding it.
  @password_params %{
    change_password: :new_password,
    reset_password: :new_password
  }

  @sign_up [:sign_up_email]

  @reset_request [:request_password_reset]

  # The OAuth endpoints that act for the signed-in user.
  @oauth_sign_in [:oauth2_authorize]
  @oauth_continue [:oauth2_continue, :oauth2_consent]

  @doc false
  def before_endpoint(endpoint, %Context{}) when endpoint in @sign_up,
    do: {:halt, Error.new(:sign_up_disabled)}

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

  def before_endpoint(endpoint, %Context{} = ctx) when endpoint in @reset_request do
    case Resolver.context_realm(ctx) do
      nil ->
        {:halt, Error.custom(:realm_required, 404, "Ask through a realm")}

      realm ->
        user = sign_in_user(ctx, :sign_in_email)

        if user != nil and not Members.enabled_member?(realm.id, user.id),
          do: answer_as_unknown(ctx),
          else: {:cont, ctx}
    end
  end

  def before_endpoint(endpoint, %Context{} = ctx) when is_map_key(@password_params, endpoint) do
    password = Map.get(ctx.params, @password_params[endpoint])

    with %Realm{} = realm <- Resolver.context_realm(ctx),
         true <- is_binary(password),
         {:error, error} <- Passwords.check(realm, password_user(endpoint, ctx), password) do
      {:halt, error}
    else
      _ok -> {:cont, ctx}
    end
  end

  def before_endpoint(endpoint, %Context{session: session} = ctx)
      when endpoint in @oauth_sign_in and not is_nil(session) do
    if live_realm_session?(ctx), do: {:cont, ctx}, else: {:cont, %{ctx | session: nil, user: nil}}
  end

  def before_endpoint(endpoint, %Context{} = ctx) when endpoint in @oauth_continue do
    if live_realm_session?(ctx), do: {:cont, ctx}, else: {:halt, Error.new(:unauthorized)}
  end

  def before_endpoint(_endpoint, ctx), do: {:cont, ctx}

  # authmk's answer for an address it doesn't know.
  defp answer_as_unknown(ctx) do
    case Authmk.Origin.check_redirect(ctx, ctx.params.redirect_to) do
      :ok -> {:respond, {:ok, %{status: true}, ctx}}
      {:error, error} -> {:halt, error}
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

  def after_endpoint(_endpoint, _ctx, result), do: result

  @doc false
  # Runs once the password (or other credential) is right, before the
  # session is made.
  def sign_in_challenge(user, remember_me, %Context{} = ctx) do
    case Resolver.context_realm(ctx) do
      nil ->
        {:cont, ctx}

      realm ->
        if Members.enabled_member?(realm.id, user.id) do
          # The browser's session so far (sign-in endpoints don't load
          # it): its realm sessions move to the new one.
          previous = Authmk.Sessions.load(ctx).session

          {:cont,
           ctx
           |> Context.put_private(:realm_remember_me, remember_me)
           |> Context.put_private(:previous_session, previous)}
        else
          {:error, Error.new(:invalid_credentials)}
        end
    end
  end

  @doc false
  def database_hook(:before_create, :session, data, %Context{conn: conn} = ctx)
      when not is_nil(conn) do
    # Sessions made by requests come from sign-ins through a realm; the
    # server's own code (conn: nil) may make others.
    if Resolver.context_realm(ctx),
      do: {:ok, data},
      else: {:error, Error.custom(:realm_required, 404, "Sign in through a realm")}
  end

  def database_hook(:after_create, :session, session, %Context{} = ctx) do
    case Resolver.context_realm(ctx) do
      nil ->
        :ok

      realm ->
        remember_me = ctx.private[:realm_remember_me] == true
        Sessions.record(realm.id, session, remember_me, ctx.private[:previous_session])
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
