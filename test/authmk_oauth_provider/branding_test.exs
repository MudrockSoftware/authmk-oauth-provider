defmodule AuthmkOAuthProvider.BrandingTest do
  use AuthmkOAuthProvider.DataCase, async: true

  import AuthmkOAuthProvider.RealmsFixtures

  alias AuthmkOAuthProvider.Realms
  alias AuthmkOAuthProvider.Realms.Branding

  defp errors(attrs) do
    changeset = Branding.changeset(%Branding{}, attrs)
    Map.new(changeset.errors, fn {field, {message, _opts}} -> {field, message} end)
  end

  test "the theme values match assets/css/app.css" do
    css = File.read!("assets/css/app.css")

    for {name, theme} <- [{"mudrock", :light}, {"mudrock-dark", :dark}] do
      [_all, block] = Regex.run(~r/name: "#{name}";(.*?)\}/s, css)
      value = fn var -> Regex.run(~r/--color-#{var}: (#[0-9a-f]{6});/, block) |> List.last() end
      values = Branding.themes()[theme]

      assert values.primary == value.("primary")
      assert values.content == value.("primary-content")
      assert values.backgrounds == [value.("base-100"), value.("base-200")]
    end
  end

  test "contrast follows WCAG" do
    assert_in_delta Branding.contrast("#000000", "#ffffff"), 21.0, 0.01
    assert_in_delta Branding.contrast("#777777", "#ffffff"), 4.48, 0.01
    assert Branding.content_color("#0b5394") == "#ffffff"
    assert Branding.content_color("#ffd966") == "#1c1f24"
  end

  test "accepts colours with enough contrast, in lower case" do
    changeset =
      Branding.changeset(%Branding{}, %{primary_color: "#0B5394", primary_color_dark: "#9fc5e8"})

    assert changeset.valid?
    assert Ecto.Changeset.get_change(changeset, :primary_color) == "#0b5394"
  end

  test "refuses colours without enough contrast or in another format" do
    # Light yellow on the light theme's off-white page; dark blue on the dark one.
    assert %{primary_color: "doesn't contrast" <> _, primary_color_dark: "doesn't" <> _} =
             errors(%{primary_color: "#ffd966", primary_color_dark: "#0b5394"})

    for bad <- ["red", "#fff", "#12345g", "#0b5394; color: red", "url(x)"] do
      assert %{primary_color: "must be a colour" <> _} = errors(%{primary_color: bad})
    end
  end

  test "logos come from https URLs" do
    assert errors(%{logo_url: "https://cdn.example.com/logo.svg"}) == %{}

    for bad <- [
          "http://example.com/logo.png",
          "javascript:alert(1)",
          "data:image/png;base64,AAAA",
          "https://user:pw@example.com/logo.png",
          "/logo.png"
        ] do
      assert %{logo_url: _} = errors(%{logo_url: bad})
    end
  end

  test "CSS variables fill unset colours from the theme" do
    assert Branding.css_variables(%Branding{}) == nil
    assert Branding.css_variables(nil) == nil

    assert Branding.css_variables(%Branding{primary_color: "#0b5394"}) ==
             "--brand-primary: #0b5394; --brand-primary-content: #ffffff; " <>
               "--brand-primary-dark: #c4a8d6; --brand-primary-dark-content: #1c1f24;"
  end

  test "stored per realm" do
    realm = realm_fixture(name: "acme")
    other = realm_fixture(name: "other")

    assert Realms.branding(realm).primary_color == nil
    assert {:ok, _branding} = Realms.update_branding(realm, %{primary_color: "#0b5394"})
    assert Realms.branding(realm).primary_color == "#0b5394"
    assert Realms.branding(other).primary_color == nil

    assert {:error, %Ecto.Changeset{}} = Realms.update_branding(realm, %{primary_color: "nope"})
  end
end
