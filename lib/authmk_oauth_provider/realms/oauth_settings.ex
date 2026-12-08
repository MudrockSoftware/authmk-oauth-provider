defmodule AuthmkOAuthProvider.Realms.OAuthSettings do
  @moduledoc """
  A realm's OAuth settings: the token lifetimes its clients get unless a
  client sets its own (`AuthmkOAuthProvider.Clients.Settings`), and who may
  register clients through dynamic registration (RFC 7591).

  Lifetimes are in seconds. The ID token lives as long as the access token
  unless `id_token_lifespan` is set; refresh tokens get the provider's
  default (30 days) unless `refresh_token_lifespan` is set, and always end
  with the session they came from.

  `client_registration`:

    * `:off` (the default): no dynamic registration;
    * `:authenticated`: the realm's signed-in members may register
      clients, which they then own;
    * `:open`: anyone may register public clients (no secret), as MCP
      clients expect.
  """

  use Ecto.Schema

  import Ecto.Changeset

  @primary_key {:realm_id, Ecto.UUID, autogenerate: false}
  @timestamps_opts [type: :utc_datetime]

  @type t :: %__MODULE__{}

  # A day, at most, for anything that isn't a refresh token.
  @day 86_400

  schema "realm_oauth_settings" do
    field :access_token_lifespan, :integer, default: 300
    field :id_token_lifespan, :integer
    field :refresh_token_lifespan, :integer
    field :code_lifespan, :integer, default: 60
    field :client_registration, Ecto.Enum, values: [:off, :authenticated, :open], default: :off

    timestamps()
  end

  @fields ~w(access_token_lifespan id_token_lifespan refresh_token_lifespan code_lifespan
             client_registration)a

  @doc "Changes to a realm's OAuth settings."
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(settings, attrs) do
    settings
    |> cast(attrs, @fields)
    |> validate_required([:access_token_lifespan, :code_lifespan, :client_registration])
    |> validate_number(:access_token_lifespan, greater_than: 0, less_than_or_equal_to: @day)
    |> validate_number(:id_token_lifespan, greater_than: 0, less_than_or_equal_to: @day)
    |> validate_number(:refresh_token_lifespan, greater_than: 0)
    |> validate_number(:code_lifespan, greater_than: 0, less_than_or_equal_to: 600)
  end
end
