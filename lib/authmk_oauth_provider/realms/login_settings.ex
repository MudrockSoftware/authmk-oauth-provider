defmodule AuthmkOAuthProvider.Realms.LoginSettings do
  @moduledoc """
  What a realm's sign-in pages offer.

    * `registration_allowed`: people may create an account through the
      realm's registration page, and become its members. Off by default.
    * `reset_password_allowed`: members may reset a forgotten password by
      email. On by default.
    * `verify_email`: members must verify their email address before they
      can sign in through the realm; a link is sent when they register and
      when they try to sign in unverified. Off by default.
    * `magic_link`: members may sign in with a link sent to their email
      address. Off by default.
    * `email_code`: members may sign in with a code sent to their email
      address. Off by default.

  A link or a code proves the member has the mailbox, so either marks the
  address verified. Neither signs anyone up: new accounts come through
  registration only. Two-factor authentication still applies.
  """

  use Ecto.Schema

  import Ecto.Changeset

  @primary_key {:realm_id, Ecto.UUID, autogenerate: false}
  @timestamps_opts [type: :utc_datetime]

  @type t :: %__MODULE__{}

  schema "realm_login_settings" do
    field :registration_allowed, :boolean, default: false
    field :reset_password_allowed, :boolean, default: true
    field :verify_email, :boolean, default: false
    field :magic_link, :boolean, default: false
    field :email_code, :boolean, default: false

    timestamps()
  end

  @fields [
    :registration_allowed,
    :reset_password_allowed,
    :verify_email,
    :magic_link,
    :email_code
  ]

  @doc "Changes to a realm's login settings."
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(settings, attrs) do
    settings
    |> cast(attrs, @fields)
    |> validate_required(@fields)
  end
end
