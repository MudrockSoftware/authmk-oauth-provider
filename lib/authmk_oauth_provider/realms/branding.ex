defmodule AuthmkOAuthProvider.Realms.Branding do
  @moduledoc """
  How a realm's sign-in pages look: a logo, and the primary colour for the
  light and the dark theme, over the `mudrock` themes.

    * `logo_url`: an `https` URL of an image shown next to the realm's
      name. The browser fetches it from there, without a referrer.
    * `primary_color` and `primary_color_dark`: `#rrggbb` colours for
      buttons, links, and focus rings in the light and dark themes. Each
      must have a contrast ratio of at least 4.5:1 (WCAG 2.2 AA) against
      its theme's page and card backgrounds; the text on primary buttons
      is white or near-black, whichever contrasts more, and must reach
      4.5:1 too. An unset colour keeps the theme's.

  There is no custom CSS: a realm's admins could use it to read what users
  type into the pages.
  """

  use Ecto.Schema

  import Ecto.Changeset

  @primary_key {:realm_id, Ecto.UUID, autogenerate: false}
  @timestamps_opts [type: :utc_datetime]

  @type t :: %__MODULE__{}

  # The mudrock themes' values (assets/css/app.css); a test keeps them equal.
  @themes %{
    light: %{primary: "#6e4a7e", content: "#ffffff", backgrounds: ["#f7f5f2", "#eeeae3"]},
    dark: %{primary: "#c4a8d6", content: "#1c1f24", backgrounds: ["#1c1f24", "#15171b"]}
  }
  @light_text "#ffffff"
  @dark_text "#1c1f24"
  @min_contrast 4.5

  schema "realm_branding" do
    field :logo_url, :string
    field :primary_color, :string
    field :primary_color_dark, :string

    timestamps()
  end

  @doc "Changes to a realm's branding. Colours are stored in lower case."
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(branding, attrs) do
    branding
    |> cast(attrs, [:logo_url, :primary_color, :primary_color_dark])
    |> validate_length(:logo_url, max: 2048)
    |> validate_change(:logo_url, &validate_logo_url/2)
    |> validate_color(:primary_color, :light)
    |> validate_color(:primary_color_dark, :dark)
  end

  @doc "The theme values the colours are checked against and fall back to."
  @spec themes() :: %{light: map(), dark: map()}
  def themes, do: @themes

  @doc """
  The CSS custom properties for the sign-in pages, or `nil` when the realm
  sets no colour. Unset colours are the theme's.
  """
  @spec css_variables(t() | nil) :: String.t() | nil
  def css_variables(%__MODULE__{primary_color: light, primary_color_dark: dark})
      when is_binary(light) or is_binary(dark) do
    light = light || @themes.light.primary
    dark = dark || @themes.dark.primary

    Enum.map_join(
      [
        {"--brand-primary", light},
        {"--brand-primary-content", content_color(light)},
        {"--brand-primary-dark", dark},
        {"--brand-primary-dark-content", content_color(dark)}
      ],
      " ",
      fn {name, value} -> "#{name}: #{value};" end
    )
  end

  def css_variables(_branding), do: nil

  @doc "White or near-black, whichever contrasts more with `color`."
  @spec content_color(String.t()) :: String.t()
  def content_color(color) do
    if contrast(color, @light_text) >= contrast(color, @dark_text),
      do: @light_text,
      else: @dark_text
  end

  @doc "The WCAG contrast ratio of two `#rrggbb` colours, from 1 to 21."
  @spec contrast(String.t(), String.t()) :: float()
  def contrast(a, b) do
    [high, low] = Enum.sort([luminance(a), luminance(b)], :desc)
    (high + 0.05) / (low + 0.05)
  end

  defp luminance("#" <> hex) do
    [r, g, b] =
      for <<channel::binary-size(2) <- hex>> do
        c = String.to_integer(channel, 16) / 255
        if c <= 0.04045, do: c / 12.92, else: :math.pow((c + 0.055) / 1.055, 2.4)
      end

    0.2126 * r + 0.7152 * g + 0.0722 * b
  end

  defp validate_color(changeset, field, theme) do
    changeset
    |> update_change(field, &String.downcase/1)
    |> validate_format(field, ~r/\A#[0-9a-f]{6}\z/, message: "must be a colour like #6e4a7e")
    |> then(fn changeset ->
      if changeset.errors[field],
        do: changeset,
        else: validate_change(changeset, field, &validate_contrast(&1, &2, theme))
    end)
  end

  defp validate_contrast(field, color, theme) do
    lowest =
      [content_color(color) | @themes[theme].backgrounds]
      |> Enum.map(&contrast(color, &1))
      |> Enum.min()

    if lowest >= @min_contrast,
      do: [],
      else: [{field, "doesn't contrast enough with the page (needs 4.5:1)"}]
  end

  defp validate_logo_url(field, url) do
    case URI.new(url) do
      {:ok, %URI{scheme: "https", host: host, userinfo: nil}} when host not in [nil, ""] -> []
      _other -> [{field, "must be an https URL"}]
    end
  end
end
