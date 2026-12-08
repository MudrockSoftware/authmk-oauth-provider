defmodule AuthmkOAuthProvider.LocalesTest do
  use ExUnit.Case, async: true

  alias AuthmkOAuthProvider.Locales

  test "every available locale has a catalogue" do
    assert Locales.available() == ["en", "tr"]

    for locale <- Locales.available(), locale != "en" do
      assert File.exists?("priv/gettext/#{locale}/LC_MESSAGES/default.po")
      assert File.exists?("priv/gettext/#{locale}/LC_MESSAGES/errors.po")
    end
  end

  test "names and lang attributes" do
    assert Locales.name("tr") == "Türkçe"
    assert Locales.html_lang("en") == "en-GB"
    assert Locales.html_lang("tr") == "tr"
  end

  describe "pick/3" do
    test "takes the first supported candidate, matching regions to languages" do
      assert Locales.pick(["de", "TR-tr", "en"], ["en", "tr"], "en") == "tr"
      assert Locales.pick(["en_US"], ["en", "tr"], "tr") == "en"
    end

    test "falls back to the default" do
      assert Locales.pick(["de", "fr"], ["en", "tr"], "tr") == "tr"
      assert Locales.pick([], ["en"], "en") == "en"
    end
  end

  describe "parse_accept_language/1" do
    test "orders tags by quality and drops q=0" do
      assert Locales.parse_accept_language("en;q=0.5, tr-TR, de;q=0, fr;q=0.8") ==
               ["tr-TR", "fr", "en"]
    end

    test "ignores malformed tags and handles nil" do
      assert Locales.parse_accept_language(nil) == []
      assert Locales.parse_accept_language("*, ../x, tr;q=1") == ["tr"]
    end

    test "reads at most 20 tags" do
      header = Enum.map_join(1..30, ",", fn _ -> "en" end)
      assert length(Locales.parse_accept_language(header)) == 20
    end
  end
end
