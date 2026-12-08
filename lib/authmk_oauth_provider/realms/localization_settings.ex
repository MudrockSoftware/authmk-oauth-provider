defmodule AuthmkOAuthProvider.Realms.LocalizationSettings do
  @moduledoc """
  The languages a realm's pages and emails come in: `supported_locales`
  (some of `AuthmkOAuthProvider.Locales.available/0`) and the
  `default_locale` among them, for requests that ask for none of them.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias AuthmkOAuthProvider.Locales

  @primary_key {:realm_id, Ecto.UUID, autogenerate: false}
  @timestamps_opts [type: :utc_datetime]

  @type t :: %__MODULE__{}

  schema "realm_localization_settings" do
    field :default_locale, :string, default: "en"
    field :supported_locales, AuthmkOAuthProvider.Clients.SpaceList, default: ["en", "tr"]

    timestamps()
  end

  @doc "Changes to a realm's languages."
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(settings, attrs) do
    settings
    |> cast(attrs, [:default_locale, :supported_locales])
    |> validate_required([:default_locale, :supported_locales])
    |> validate_change(:supported_locales, &validate_locales/2)
    |> validate_default()
  end

  # `validate_subset/3` and `validate_length/3` need an array type.
  defp validate_locales(field, []), do: [{field, "can't be blank"}]

  defp validate_locales(field, locales) do
    if Enum.all?(locales, &(&1 in Locales.available())),
      do: [],
      else: [{field, "has an invalid entry"}]
  end

  defp validate_default(changeset) do
    default = get_field(changeset, :default_locale)

    if default in (get_field(changeset, :supported_locales) || []),
      do: changeset,
      else: add_error(changeset, :default_locale, "must be one of the supported locales")
  end
end
