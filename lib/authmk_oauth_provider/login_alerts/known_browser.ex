defmodule AuthmkOAuthProvider.LoginAlerts.KnownBrowser do
  @moduledoc "A browser a user has signed in from: the hash of its browser cookie."

  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @timestamps_opts [type: :utc_datetime]

  @type t :: %__MODULE__{}

  schema "known_browsers" do
    field :user_id, Ecto.UUID
    field :browser_hash, :string
    field :last_seen_at, :utc_datetime

    timestamps()
  end
end
