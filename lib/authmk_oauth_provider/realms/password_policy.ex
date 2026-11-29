defmodule AuthmkOAuthProvider.Realms.PasswordPolicy do
  @moduledoc """
  The passwords a realm accepts when a password is set through it (sign-up,
  reset, change).

  Users are server-wide, so a password set through one realm is the user's
  password everywhere; each realm checks the passwords set through it.

    * `min_length`, `max_length`: in characters.
    * `min_digits`, `min_lowercase`, `min_uppercase`, `min_special`: how
      many of each kind of character.
    * `not_username`, `not_email`: refuse the user's username or email.
    * `history`: refuse the user's last `history` passwords (the current
      one included); `0` turns it off.
    * `breached`: refuse passwords found in public data breaches, asking
      Have I Been Pwned with only the first five characters of the
      password's SHA-1 hash (k-anonymity).
  """

  use Ecto.Schema

  import Ecto.Changeset

  @primary_key {:realm_id, Ecto.UUID, autogenerate: false}
  @timestamps_opts [type: :utc_datetime]

  @type t :: %__MODULE__{}

  schema "realm_password_policies" do
    field :min_length, :integer, default: 8
    field :max_length, :integer, default: 128
    field :min_digits, :integer, default: 0
    field :min_lowercase, :integer, default: 0
    field :min_uppercase, :integer, default: 0
    field :min_special, :integer, default: 0
    field :not_username, :boolean, default: true
    field :not_email, :boolean, default: true
    field :history, :integer, default: 0
    field :breached, :boolean, default: false

    timestamps()
  end

  @counts ~w(min_digits min_lowercase min_uppercase min_special)a
  @fields [:min_length, :max_length, :not_username, :not_email, :history, :breached] ++ @counts

  @doc "Changes to a password policy."
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(policy, attrs) do
    changeset =
      policy
      |> cast(attrs, @fields)
      |> validate_required(@fields)
      # authmk's own limits for passwords are 8 to 128 characters.
      |> validate_number(:min_length, greater_than_or_equal_to: 8, less_than_or_equal_to: 128)
      |> validate_number(:max_length, greater_than_or_equal_to: 8, less_than_or_equal_to: 128)
      |> validate_number(:history, greater_than_or_equal_to: 0, less_than_or_equal_to: 24)

    changeset =
      Enum.reduce(@counts, changeset, fn field, changeset ->
        validate_number(changeset, field, greater_than_or_equal_to: 0, less_than_or_equal_to: 128)
      end)

    if get_field(changeset, :min_length) > get_field(changeset, :max_length),
      do: add_error(changeset, :max_length, "must not be less than the minimum length"),
      else: changeset
  end
end
