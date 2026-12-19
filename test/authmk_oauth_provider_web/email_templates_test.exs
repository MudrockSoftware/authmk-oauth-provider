defmodule AuthmkOAuthProviderWeb.EmailTemplatesTest do
  use ExUnit.Case, async: true

  alias AuthmkOAuthProvider.Realms.Branding
  alias AuthmkOAuthProviderWeb.EmailTemplates

  @url "https://id.test/auth/verify-email?token=abc&callback_url=%2F"
  @kinds [:verification, :reset_password, :change_email, :delete_account]

  test "every email in every language has a subject, both parts, and the link" do
    for kind <- @kinds, locale <- AuthmkOAuthProvider.Locales.available() do
      email = EmailTemplates.render(kind, @url, "Acme", nil, locale)

      assert email.subject =~ "Acme"
      assert email.text =~ @url
      assert email.html =~ "https://id.test/auth/verify-email?token=abc&amp;callback_url=%2F"
      assert email.html =~ "<!DOCTYPE html>"
    end
  end

  test "Turkish copy differs from English" do
    en = EmailTemplates.render(:verification, @url, "Acme", nil, "en")
    tr = EmailTemplates.render(:verification, @url, "Acme", nil, "tr")

    refute en.subject == tr.subject
    assert tr.html =~ ~s(lang="tr")
    assert en.html =~ ~s(lang="en-GB")
  end

  test "the realm's name and logo are escaped" do
    branding = %Branding{logo_url: ~s(https://cdn.test/a.png"><script>x</script>)}

    email =
      EmailTemplates.render(:reset_password, @url, "<b>Acme</b>", branding, "en")

    refute email.html =~ "<b>Acme</b>"
    refute email.html =~ "<script>"
    assert email.html =~ "&lt;b&gt;Acme&lt;/b&gt;"
  end

  test "the button uses the realm's colour with readable text" do
    light = EmailTemplates.render(:verification, @url, "Acme", nil, "en")
    assert light.html =~ "background-color:#6e4a7e;color:#ffffff"

    branded =
      EmailTemplates.render(
        :verification,
        @url,
        "Acme",
        %Branding{primary_color: "#0b5394"},
        "en"
      )

    assert branded.html =~ "background-color:#0b5394;color:#ffffff"
  end
end
