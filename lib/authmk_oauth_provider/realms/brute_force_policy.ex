defmodule AuthmkOAuthProvider.Realms.BruteForcePolicy do
  @moduledoc """
  How a realm locks a user out after failed sign-ins through it.

  Every `max_failures` failures in a row lock the user out of the realm
  for `wait_increment` seconds times the number of times that happened, up
  to `max_wait`. A failure more than `failure_reset` seconds after the
  previous one starts the count again. With `permanent_lockout`, the user
  is locked out until an admin unlocks them: at once, or after
  `max_temporary_lockouts` temporary lockouts when that is more than `0`.

  Lockouts are per realm: a user locked out of one realm can still sign in
  to the others. Requests from one address are limited server-wide by
  authmk's rate limits.
  """

  use Ecto.Schema

  import Ecto.Changeset

  @primary_key {:realm_id, Ecto.UUID, autogenerate: false}
  @timestamps_opts [type: :utc_datetime]

  @type t :: %__MODULE__{}

  schema "realm_brute_force_policies" do
    field :enabled, :boolean, default: true
    field :max_failures, :integer, default: 30
    field :wait_increment, :integer, default: 60
    field :max_wait, :integer, default: 900
    field :failure_reset, :integer, default: 43_200
    field :permanent_lockout, :boolean, default: false
    field :max_temporary_lockouts, :integer, default: 0

    timestamps()
  end

  @fields ~w(enabled max_failures wait_increment max_wait failure_reset permanent_lockout
             max_temporary_lockouts)a

  @doc "Changes to a brute-force policy."
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(policy, attrs) do
    policy
    |> cast(attrs, @fields)
    |> validate_required(@fields)
    |> validate_number(:max_failures, greater_than: 0, less_than_or_equal_to: 10_000)
    |> validate_number(:wait_increment, greater_than: 0)
    |> validate_number(:max_wait, greater_than: 0)
    |> validate_number(:failure_reset, greater_than: 0)
    |> validate_number(:max_temporary_lockouts, greater_than_or_equal_to: 0)
  end
end
