defmodule AuthmkOAuthProvider.Realms.Realm do
  @moduledoc """
  A realm: its own clients, keys, issuer, and policies over the server's
  one pool of users.

  Its id is the id of the authmk organization it is (`organizations`), so
  the realm is authmk's tenant and the owner (`reference_id`) of its OAuth
  clients. `name` is the realm's path segment (`/realms/{name}/...`) and
  its organization's slug.

  Session lifetimes are in seconds. A sign-in counts for the realm while
  it is younger than `session_max_lifespan` and was used in the last
  `session_idle_timeout`; with "remember me", the `remember_me_*` values
  apply instead when they are set.
  """

  use Ecto.Schema

  import Ecto.Changeset

  @primary_key {:id, Ecto.UUID, autogenerate: false}
  @timestamps_opts [type: :utc_datetime]

  # Path segments that would clash with the server's own routes or read
  # badly in URLs.
  @name_format ~r/\A[a-z0-9](?:[a-z0-9_-]{0,62}[a-z0-9])?\z/

  @type t :: %__MODULE__{}

  schema "realms" do
    field :name, :string
    field :display_name, :string
    field :enabled, :boolean, default: true
    field :frontend_url, :string
    field :session_idle_timeout, :integer, default: 1_800
    field :session_max_lifespan, :integer, default: 36_000
    field :remember_me, :boolean, default: false
    field :remember_me_idle_timeout, :integer
    field :remember_me_max_lifespan, :integer

    has_one :password_policy, AuthmkOAuthProvider.Realms.PasswordPolicy, foreign_key: :realm_id

    has_one :brute_force_policy, AuthmkOAuthProvider.Realms.BruteForcePolicy,
      foreign_key: :realm_id

    timestamps()
  end

  @fields ~w(name display_name enabled frontend_url session_idle_timeout session_max_lifespan
             remember_me remember_me_idle_timeout remember_me_max_lifespan)a

  @doc "Changes to a realm's settings."
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(realm, attrs) do
    realm
    |> cast(attrs, @fields)
    |> update_change(:name, &String.downcase/1)
    |> validate_required([:name, :enabled, :session_idle_timeout, :session_max_lifespan])
    |> validate_format(:name, @name_format,
      message:
        "use 1 to 64 lowercase letters, digits, - and _, starting and ending with a letter or digit"
    )
    |> validate_length(:display_name, max: 255)
    |> validate_frontend_url()
    |> validate_number(:session_idle_timeout, greater_than: 0)
    |> validate_number(:session_max_lifespan, greater_than: 0)
    |> validate_number(:remember_me_idle_timeout, greater_than: 0)
    |> validate_number(:remember_me_max_lifespan, greater_than: 0)
    |> unique_constraint(:name)
  end

  defp validate_frontend_url(changeset) do
    validate_change(changeset, :frontend_url, fn :frontend_url, url ->
      case URI.new(url) do
        {:ok, %URI{scheme: scheme, host: host, query: nil, fragment: nil}}
        when scheme in ["http", "https"] and is_binary(host) and host != "" ->
          cond do
            String.ends_with?(url, "/") -> [frontend_url: ~s(must not end with "/")]
            String.length(url) > 2_000 -> [frontend_url: "is too long"]
            true -> []
          end

        _invalid ->
          [frontend_url: "must be an http or https URL without query or fragment"]
      end
    end)
  end
end
