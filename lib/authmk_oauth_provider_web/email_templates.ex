defmodule AuthmkOAuthProviderWeb.EmailTemplates do
  @moduledoc """
  The emails a realm sends (`AuthmkOAuthProvider.Emails`), in the
  recipient's language and with the realm's name, logo, and primary colour
  (`Realms.Branding`).

  Each email has a plain-text and an HTML part. The HTML uses tables and
  inline styles, as email clients need, with the `mudrock` light theme's
  colours (the realm's primary colour on the button) and a light colour
  scheme only, since many clients can't switch. Everything interpolated is
  escaped by HEEx.
  """

  use Phoenix.Component
  use Gettext, backend: AuthmkOAuthProviderWeb.Gettext

  alias AuthmkOAuthProvider.Locales
  alias AuthmkOAuthProvider.Realms.Branding
  alias Phoenix.HTML.Safe

  @type kind ::
          :verification
          | :reset_password
          | :change_email
          | :change_email_confirmation
          | :delete_account
          | :magic_link
          | :login_alert

  @typedoc "Facts an email lists (a login alert's time, browser, and IP address)."
  @type details :: [{:time | :browser | :ip_address | :new_email, String.t()}]

  @type email :: %{subject: String.t(), text: String.t(), html: String.t()}

  # The mudrock light theme (assets/css/app.css).
  @page "#eeeae3"
  @card "#f7f5f2"
  @border "#e2dcd2"
  @text "#1c1f24"
  # 7:1 on the card.
  @muted "#4d5057"
  @font ~s('Inter Variable', Inter, system-ui, -apple-system, 'Segoe UI', Roboto, sans-serif)

  @doc """
  An email of `kind` with a link to `url`, for the realm called
  `realm_name`, in `locale`. `branding` is the realm's, or `nil`.
  `details` are listed above the link.
  """
  @spec render(kind(), String.t(), String.t(), Branding.t() | nil, String.t(), details()) ::
          email()
  def render(kind, url, realm_name, branding, locale, details \\ []) do
    Gettext.with_locale(AuthmkOAuthProviderWeb.Gettext, locale, fn ->
      copy = copy(kind, realm_name)
      primary = (branding && branding.primary_color) || Branding.themes().light.primary

      assigns =
        Map.merge(copy, %{
          details: Enum.map(details, fn {key, value} -> {detail_label(key), value} end),
          code: nil,
          url: url,
          realm_name: realm_name,
          logo_url: branding && branding.logo_url,
          html_lang: Locales.html_lang(locale),
          button: "background-color:#{primary};color:#{Branding.content_color(primary)}",
          link_color: primary
        })

      %{subject: copy.subject, text: text(assigns), html: html(assigns)}
    end)
  end

  @doc """
  An email of `kind` (`:email_code`) with a one-time `code`, for the realm
  called `realm_name`, in `locale`. `branding` is the realm's, or `nil`.
  """
  @spec render_code(:email_code, String.t(), String.t(), Branding.t() | nil, String.t()) ::
          email()
  def render_code(:email_code, code, realm_name, branding, locale) do
    Gettext.with_locale(AuthmkOAuthProviderWeb.Gettext, locale, fn ->
      copy = %{
        subject: gettext("Your sign-in code for %{realm}", realm: realm_name),
        intro: gettext("Enter this code to sign in to %{realm}.", realm: realm_name),
        action: gettext("Sign-in code"),
        outro:
          gettext(
            "The code works for 10 minutes. If you didn't ask for it, ignore this email: nobody can sign in without it."
          )
      }

      primary = (branding && branding.primary_color) || Branding.themes().light.primary

      assigns =
        Map.merge(copy, %{
          details: [],
          code: code,
          url: nil,
          realm_name: realm_name,
          logo_url: branding && branding.logo_url,
          html_lang: Locales.html_lang(locale),
          button: nil,
          link_color: primary
        })

      %{subject: copy.subject, text: text(assigns), html: html(assigns)}
    end)
  end

  defp detail_label(:time), do: gettext("When")
  defp detail_label(:browser), do: gettext("Browser")
  defp detail_label(:ip_address), do: gettext("IP address")
  defp detail_label(:new_email), do: gettext("New address")

  defp copy(:login_alert, realm) do
    %{
      subject: gettext("New sign-in to your %{realm} account", realm: realm),
      intro:
        gettext(
          "Your %{realm} account was just signed in to from a browser it hasn't used before.",
          realm: realm
        ),
      action: gettext("Review your account's security"),
      outro:
        gettext(
          "If this was you, there's nothing to do. If it wasn't, reset your password now and turn on two-factor authentication."
        )
    }
  end

  defp copy(:magic_link, realm) do
    %{
      subject: gettext("Sign in to %{realm}", realm: realm),
      intro: gettext("Use this link to sign in to %{realm}. It works once.", realm: realm),
      action: gettext("Sign in"),
      outro:
        gettext(
          "The link works for 10 minutes. If you didn't ask for it, ignore this email: nobody can sign in without it."
        )
    }
  end

  defp copy(:verification, realm) do
    %{
      subject: gettext("Verify your email address for %{realm}", realm: realm),
      intro:
        gettext("Confirm that this is your email address to sign in to %{realm}.", realm: realm),
      action: gettext("Verify email address"),
      outro: gettext("If you didn't create an account, ignore this email.")
    }
  end

  defp copy(:reset_password, realm) do
    %{
      subject: gettext("Reset your password for %{realm}", realm: realm),
      intro:
        gettext(
          "Someone asked to reset the password of your %{realm} account. If it was you, choose a new one.",
          realm: realm
        ),
      action: gettext("Choose a new password"),
      outro:
        gettext(
          "The link works for an hour. If you didn't ask for it, ignore this email: your password stays the same."
        )
    }
  end

  defp copy(:change_email, realm) do
    %{
      subject: gettext("Confirm your new email address for %{realm}", realm: realm),
      intro:
        gettext("Confirm this address to make it your %{realm} account's email address.",
          realm: realm
        ),
      action: gettext("Confirm email address"),
      outro: gettext("If you didn't ask for this, ignore this email.")
    }
  end

  defp copy(:change_email_confirmation, realm) do
    %{
      subject: gettext("Approve changing your email address for %{realm}", realm: realm),
      intro:
        gettext(
          "Someone asked to change the email address of your %{realm} account. If it was you, approve it; the new address then gets a link to confirm.",
          realm: realm
        ),
      action: gettext("Approve the change"),
      outro:
        gettext(
          "If you didn't ask for this, ignore this email: your address stays, and you may want to change your password."
        )
    }
  end

  defp copy(:delete_account, realm) do
    %{
      subject: gettext("Confirm deleting your %{realm} account", realm: realm),
      intro: gettext("This deletes your %{realm} account for good.", realm: realm),
      action: gettext("Delete my account"),
      outro: gettext("If you didn't ask for this, ignore this email: your account stays.")
    }
  end

  defp text(%{code: code} = assigns) when is_binary(code) do
    """
    #{assigns.intro}

    #{assigns.action}: #{code}

    #{assigns.outro}

    #{assigns.realm_name}
    """
  end

  defp text(assigns) do
    """
    #{assigns.intro}#{text_details(assigns.details)}

    #{assigns.action}: #{assigns.url}

    #{assigns.outro}

    #{assigns.realm_name}
    """
  end

  defp text_details([]), do: ""

  defp text_details(details),
    do: "\n\n" <> Enum.map_join(details, "\n", fn {label, value} -> "#{label}: #{value}" end)

  defp html(assigns) do
    assigns =
      Map.merge(assigns, %{
        page: @page,
        card: @card,
        border: @border,
        text: @text,
        muted: @muted,
        font: @font
      })

    ~H"""
    <!DOCTYPE html>
    <html lang={@html_lang}>
      <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width, initial-scale=1" />
        <meta name="color-scheme" content="light only" />
        <title>{@subject}</title>
      </head>
      <body style={"margin:0;padding:0;background-color:#{@page};"}>
        <table
          role="presentation"
          width="100%"
          cellpadding="0"
          cellspacing="0"
          style={"background-color:#{@page};"}
        >
          <tr>
            <td align="center" style="padding:32px 12px;">
              <table
                role="presentation"
                width="100%"
                cellpadding="0"
                cellspacing="0"
                style={"max-width:480px;background-color:#{@card};border:1px solid #{@border};border-radius:12px;"}
              >
                <tr>
                  <td style={"padding:32px;font-family:#{@font};font-size:16px;line-height:1.5;color:#{@text};"}>
                    <img
                      :if={@logo_url}
                      src={@logo_url}
                      alt=""
                      height="32"
                      style="display:block;height:32px;width:auto;border:0;margin:0 0 12px;"
                    />
                    <p style="margin:0 0 24px;font-weight:600;">{@realm_name}</p>
                    <h1 style="margin:0 0 16px;font-size:20px;line-height:1.3;font-weight:600;">
                      {@subject}
                    </h1>
                    <p style="margin:0 0 24px;">{@intro}</p>
                    <table
                      :if={@details != []}
                      role="presentation"
                      cellpadding="0"
                      cellspacing="0"
                      style="margin:0 0 24px;font-size:14px;"
                    >
                      <tr :for={{label, value} <- @details}>
                        <td style={"padding:2px 16px 2px 0;color:#{@muted};"}>{label}</td>
                        <td style="padding:2px 0;">{value}</td>
                      </tr>
                    </table>
                    <p
                      :if={@code}
                      aria-label={@action}
                      style={"margin:0 0 24px;font-size:28px;font-weight:600;letter-spacing:6px;font-family:ui-monospace,Menlo,Consolas,monospace;color:#{@text};"}
                    >
                      {@code}
                    </p>
                    <p :if={@url} style="margin:0 0 24px;">
                      <a
                        href={@url}
                        style={"display:inline-block;padding:12px 20px;border-radius:8px;font-weight:600;text-decoration:none;#{@button}"}
                      >
                        {@action}
                      </a>
                    </p>
                    <p :if={@url} style={"margin:0 0 16px;font-size:14px;color:#{@muted};"}>
                      {gettext("If the button doesn't work, open this link:")}<br />
                      <a href={@url} style={"color:#{@link_color};word-break:break-all;"}>{@url}</a>
                    </p>
                    <p style={"margin:0;font-size:14px;color:#{@muted};"}>{@outro}</p>
                  </td>
                </tr>
              </table>
            </td>
          </tr>
        </table>
      </body>
    </html>
    """
    |> Safe.to_iodata()
    |> IO.iodata_to_binary()
  end
end
