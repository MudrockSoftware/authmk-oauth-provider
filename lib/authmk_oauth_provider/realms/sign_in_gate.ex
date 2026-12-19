defmodule AuthmkOAuthProvider.Realms.SignInGate do
  @moduledoc """
  An authmk plugin that runs the realm's sign-in checks once the credential
  is right: the `:checks` function (`Realms.Policy.sign_in_challenge/3`,
  through the auth module: an enabled member, a verified email address
  where the realm asks for one).

  authmk runs plugins' hooks in the order they are listed and the auth
  module's last, so this is listed before `Authmk.Plugins.TwoFactor`:
  someone who can't sign in to the realm never gets a second-factor prompt,
  which would also tell them the account exists and has 2FA on.

  The checks are an option, not a call written here: the auth module
  depends on its plugins at compile time, and `Realms.Policy` depends on
  the auth module.
  """

  use Authmk.Plugin

  alias Authmk.Context

  @impl true
  def init(opts), do: NimbleOptions.validate!(opts, checks: [type: {:fun, 3}, required: true])

  @impl true
  def sign_in_challenge(user, remember_me, %Context{} = ctx) do
    checks = Context.plugin_opts(ctx, __MODULE__)[:checks]
    checks.(user, remember_me, ctx)
  end
end
