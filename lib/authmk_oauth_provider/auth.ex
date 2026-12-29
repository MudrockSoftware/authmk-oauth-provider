defmodule AuthmkOAuthProvider.Auth do
  @moduledoc """
  The server's authmk module: users, sessions, sign-in methods, and the
  OAuth 2.1 / OpenID Connect provider.

  Realms are authmk organizations (`AuthmkOAuthProvider.Realms`). Users are
  one server-wide pool and join realms as organization members. The realm
  of a request is authmk's `tenant` (the realm's id, which is its
  organization's id): the OAuth provider and the JWT plugin keep clients,
  tokens, and signing keys per realm.

  authmk is mounted twice (`AuthmkOAuthProviderWeb.Router`): at
  `/realms/{realm}/auth/*` with the realm as tenant, and at `/auth/*`
  without one, for links that are not about a realm (email verification,
  password reset). Signing in needs a realm (`AuthmkOAuthProvider.Realms.Policy`).
  The OAuth provider's endpoints are also served, and advertised, at their
  compatible paths (`/realms/{realm}/protocol/openid-connect/*` and
  `/realms/{realm}/.well-known/*`, `AuthmkOAuthProviderWeb.Plugs.OpenIDConnect`).

  The options that come from the TOML file (secret, base URL) are put in
  the application environment before this module starts
  (`AuthmkOAuthProvider.Application`).
  """

  alias AuthmkOAuthProvider.Config.Secret
  alias AuthmkOAuthProvider.Emails
  alias AuthmkOAuthProvider.Realms.{Members, Policy, Resolver}
  alias Plug.Crypto.KeyGenerator

  use Authmk,
    otp_app: :authmk_oauth_provider,
    repo: AuthmkOAuthProvider.Repo,
    # Time-ordered UUIDs: better index locality on every adapter.
    primary_key: :uuid_v7,
    tenant: &__MODULE__.tenant/1,
    # Links authmk builds (emails, error pages) under the realm's authmk.
    endpoint_base_url: &__MODULE__.endpoint_base_url/1,
    # Checking a sign-in code without using it up: our pages never need it.
    disabled_paths: [
      "/email-otp/check-verification-otp",
      "/audit-log/list",
      "/audit-log/list-all"
    ],
    # Members change their address from a realm's account page: a verified
    # one only once the current address approves and the new one confirms.
    user: [change_email: [enabled: true, confirm_current_email: true]],
    schema: [
      # A member can be turned off in a realm without leaving it.
      member: [additional_fields: [enabled: [type: :boolean, default: true, input: false]]]
    ],
    plugins: [
      Authmk.Plugins.EmailPassword,
      Authmk.Plugins.Username,
      Authmk.Plugins.Admin,
      # Only where a realm's password policy asks (Realms.Passwords).
      {Authmk.Plugins.HaveIBeenPwned, endpoints: []},
      # The realm's sign-in checks, before any second factor is asked for.
      {AuthmkOAuthProvider.Realms.SignInGate, checks: &__MODULE__.sign_in_checks/3},
      # Authenticator apps, backup codes, and trusted browsers. Users are
      # server-wide, so their second factor is too.
      # The second-step page says "30 days".
      {Authmk.Plugins.TwoFactor, issuer: &__MODULE__.two_factor_issuer/1, trust_device_days: 30},
      # Signing in with a link or a code by email, where a realm allows it
      # (Realms.LoginSettings). Never a sign-up: accounts come through
      # registration, with the realm's rules.
      {Authmk.Plugins.MagicLink,
       send_magic_link: &__MODULE__.send_magic_link/2, disable_sign_up: true, expires_in: 600},
      # Only sign-in codes: the realm's pages use links for verifying an
      # address, resetting a password, and changing an address.
      {Authmk.Plugins.EmailOTP,
       send_otp: &__MODULE__.send_email_code/2,
       types: [:sign_in],
       disable_sign_up: true,
       expires_in: 600},
      # Passkeys, where a realm allows them (Realms.LoginSettings). One that
      # verified the user (PIN, biometrics) counts as two factors.
      # On the realm's frontend URL, named after the realm.
      # Who did what, per realm (the realm is the event's tenant). Read in
      # the admin console; the JSON endpoints are off (`disabled_paths`).
      {Authmk.Plugins.AuditLog, tenants: true, retention_days: 90},
      {Authmk.Plugins.Passkey,
       origin: &__MODULE__.passkey_origin/1,
       rp_id: &__MODULE__.passkey_rp_id/1,
       rp_name: &__MODULE__.passkey_rp_name/1,
       user_verification: "preferred"},
      # Realms. They are created by the server, never by users.
      {Authmk.Plugins.Organization,
       allow_user_to_create_organization: false, membership_limit: 1_000_000_000},
      # Keys per realm. RS256 is what most relying parties support.
      {Authmk.Plugins.JWT,
       algorithm: "RS256", extra_algorithms: ["ES256", "EdDSA"], tenants: true},
      {
        Authmk.Plugins.OAuthProvider,
        # Each realm decides whether, and for whom (Realms.OAuthSettings,
        # enforced by Realms.Policy).
        tenants: true,
        jwt_access_tokens: true,
        issuer: &__MODULE__.issuer/1,
        endpoint_url: &__MODULE__.endpoint_url/2,
        metadata: &__MODULE__.metadata/1,
        login_page: &__MODULE__.login_page/1,
        consent_page: &__MODULE__.consent_page/1,
        logout_page: &__MODULE__.logout_page/1,
        reference_access: &__MODULE__.member_access?/3,
        client_options: &__MODULE__.client_options/2,
        claims: &__MODULE__.claims/1,
        access_token_claims: &__MODULE__.access_token_claims/1,
        allow_dynamic_client_registration: true,
        allow_unauthenticated_client_registration: true,
        scopes: AuthmkOAuthProvider.Scopes.all()
      }
    ]

  @doc """
  Puts authmk's options from the server config (`AuthmkOAuthProvider.Config`)
  in the application environment, where authmk reads them when it starts.
  Its secret is derived from `[server] secret_key_base`, so there is one
  secret to keep. Options already there (`config/test.exs`) win, and
  `overrides` win over both.
  """
  @spec configure(map(), keyword()) :: :ok
  def configure(config, overrides \\ []) do
    secret =
      config.server.secret_key_base
      |> Secret.value()
      |> KeyGenerator.generate("authmk secret", length: 32)
      |> Base.url_encode64(padding: false)

    settings =
      Keyword.merge(
        [secret: secret, base_url: config.server.public_url],
        Application.get_env(:authmk_oauth_provider, __MODULE__, [])
      )
      |> Keyword.merge(overrides)

    Application.put_env(:authmk_oauth_provider, __MODULE__, settings)
  end

  # The functions the options above name. They live here, not in Realms,
  # so this module doesn't depend on Realms at compile time.

  @doc false
  defdelegate tenant(conn), to: Resolver

  @doc false
  defdelegate issuer(ctx), to: Resolver

  @doc false
  defdelegate endpoint_url(name, ctx), to: Resolver

  @doc false
  defdelegate endpoint_base_url(ctx), to: Resolver

  @doc false
  defdelegate passkey_origin(ctx), to: Resolver

  @doc false
  defdelegate passkey_rp_id(ctx), to: Resolver

  @doc false
  defdelegate passkey_rp_name(ctx), to: Resolver

  @doc false
  defdelegate metadata(document), to: Resolver

  @doc false
  defdelegate login_page(ctx), to: Resolver

  @doc false
  defdelegate logout_page(ctx), to: Resolver

  @doc false
  defdelegate client_options(client, ctx), to: AuthmkOAuthProvider.Clients, as: :options

  @doc false
  defdelegate claims(data), to: AuthmkOAuthProvider.Claims

  @doc false
  defdelegate access_token_claims(data), to: AuthmkOAuthProvider.Claims

  @doc false
  defdelegate consent_page(ctx), to: Resolver

  @doc false
  defdelegate member_access?(user, realm_id, ctx), to: Members, as: :access?

  @impl Authmk
  defdelegate before_endpoint(endpoint, ctx), to: Policy

  @impl Authmk
  defdelegate after_endpoint(endpoint, ctx, result), to: Policy

  @impl Authmk
  defdelegate database_hook(event, model, data, ctx), to: Policy

  @doc false
  defdelegate sign_in_checks(user, remember_me, ctx), to: Policy, as: :sign_in_challenge

  @doc false
  defdelegate two_factor_issuer(ctx), to: Policy

  # Not an `Authmk` callback: a plugin's, which authmk also asks the auth
  # module. A realm's pages and emails carry its name.
  @doc false
  defdelegate branding(ctx), to: Resolver

  # Emails, sent for the realm they are about (`AuthmkOAuthProvider.Emails`).

  @impl Authmk
  def send_verification_email(data, ctx), do: Emails.deliver(:verification, data, ctx)

  @impl Authmk
  def send_reset_password(data, ctx), do: Emails.deliver(:reset_password, data, ctx)

  @impl Authmk
  def send_change_email_verification(data, ctx), do: Emails.deliver(:change_email, data, ctx)

  @impl Authmk
  def send_change_email_confirmation(data, ctx),
    do: Emails.deliver(:change_email_confirmation, data, ctx)

  @impl Authmk
  def send_delete_account_verification(data, ctx),
    do: Emails.deliver(:delete_account, data, ctx)

  # Not an authmk callback: AuthmkOAuthProvider.LoginAlerts runs it in
  # authmk's background, as authmk runs its own emails.
  @doc false
  def send_login_alert(data, ctx), do: AuthmkOAuthProvider.LoginAlerts.deliver(data, ctx)

  @doc false
  def send_magic_link(data, ctx) do
    case Resolver.context_realm(ctx) do
      nil ->
        {:error, :disabled}

      _realm ->
        Emails.deliver(:magic_link, data, ctx)
    end
  end

  # Only sign-in codes (EmailOTP's `types` above).
  @doc false
  def send_email_code(data, ctx), do: Emails.deliver(:email_code, data, ctx)
end
