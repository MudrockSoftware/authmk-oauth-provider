defmodule AuthmkOAuthProviderWeb.AdminAuth do
  @moduledoc """
  The admin console's `on_mount` hook: after `Authmk.LiveView`'s
  `:current_user`, only admins (`AuthmkOAuthProvider.Admins`) stay; others
  go to the master realm's sign-in page. It runs on every mount, so a
  revoked session or admin right ends access at the next one.
  """

  import Phoenix.LiveView, only: [redirect: 2]

  alias AuthmkOAuthProvider.Admins

  @login "/realms/master/login?return=admin"

  @doc false
  def on_mount(:repo, _params, _session, socket) do
    :ok = AuthmkOAuthProvider.Repo.inherit_dynamic_repo()
    {:cont, socket}
  end

  def on_mount(:require_admin, _params, _session, socket) do
    if Admins.allowed?(socket.assigns.current_user, socket.assigns.current_session),
      do: {:cont, socket},
      else: {:halt, redirect(socket, to: @login)}
  end
end
