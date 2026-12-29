defmodule AuthmkOAuthProviderWeb.AdminConsoleTest do
  # The admin console, as an admin of the master realm would use it.
  use AuthmkOAuthProviderWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import AuthmkOAuthProvider.RealmsFixtures
  import AuthmkOAuthProviderWeb.OIDCHelpers

  alias AuthmkOAuthProvider.{Clients, Groups, Realms, Roles, Users}
  alias AuthmkOAuthProvider.Realms.Members

  setup do
    master = realm_fixture(name: "master")
    acme = realm_fixture(name: "acme")
    root = user_fixture(%{email: "root@example.com"}, [])
    {:ok, _member} = Members.add(master, root.id, "owner")
    %{master: master, acme: acme, root: root}
  end

  defp admin(conn), do: sign_in(conn, "master", "root@example.com")

  test "only signed-in admins of the master realm get in", %{conn: conn, acme: acme} do
    assert {:error, {:redirect, %{to: "/realms/master/login"}}} = live(conn, "/admin")

    ada = user_fixture(%{email: "ada@example.com"}, [acme])
    # A member of another realm, even signed in there, isn't an admin.
    assert {:error, {:redirect, _}} = live(sign_in(conn, "acme", ada.email), "/admin")

    # A plain member of the master realm isn't either.
    {:ok, _member} = Members.add(Realms.get_by_name("master"), ada.id)
    assert {:error, {:redirect, _}} = live(sign_in(conn, "master", ada.email), "/admin")

    assert {:ok, _view, html} = live(admin(conn), "/admin")
    assert html =~ "acme"
  end

  test "the master realm's page links admins to the console", %{conn: conn} do
    conn = conn |> admin() |> get("/realms/master/login")
    assert conn.resp_body =~ ~s(id="admin-console")
  end

  test "realms: create one and change its settings", %{conn: conn} do
    conn = admin(conn)
    {:ok, view, _html} = live(conn, "/admin")

    assert {:error, {:live_redirect, %{to: "/admin/realms/globex"}}} =
             view
             |> form("#realm-form", realm: %{name: "globex", display_name: "Globex"})
             |> render_submit()

    {:ok, view, _html} = live(conn, "/admin/realms/globex")

    view
    |> form("#realm-settings-form", realm: %{display_name: "Globex Corp", remember_me: "true"})
    |> render_submit()

    view |> form("#login-settings-form", login_settings: %{magic_link: "true"}) |> render_submit()

    globex = Realms.get_by_name("globex")
    assert globex.display_name == "Globex Corp"
    assert globex.remember_me
    assert Realms.login_settings(globex).magic_link

    assert {:error, {:live_redirect, %{to: "/admin"}}} =
             view |> element("#delete-realm") |> render_click()

    assert Realms.get_by_name("globex") == nil
  end

  test "users: add, give roles and groups, disable, remove", %{conn: conn, acme: acme} do
    {:ok, admin_role} = Roles.create(acme, %{name: "admin"})
    {:ok, staff} = Groups.create(acme, %{name: "staff"})
    conn = admin(conn)
    {:ok, view, _html} = live(conn, "/admin/realms/acme/users")

    {:error, {:live_redirect, %{to: path}}} =
      view
      |> form("#user-form", user: %{email: "Bob@Example.com", name: "Bob", password: password()})
      |> render_submit()

    [%{user: bob}] = Users.list(acme, "bob")
    assert path == "/admin/realms/acme/users/#{bob.id}"

    {:ok, view, _html} = live(conn, path)
    view |> form("#grant-role-form", role_id: admin_role.id) |> render_submit()
    view |> form("#join-group-form", group_id: staff.id) |> render_submit()
    assert has_element?(view, "#effective-roles", "admin")
    assert Groups.member_ids(staff) == [bob.id]

    # Bob signs in with the password the admin set.
    _bob_conn = sign_in(build_conn(), "acme", "bob@example.com")
    assert [_session] = Realms.Sessions.list(acme, user_id: bob.id)

    view |> element("#toggle-enabled") |> render_click()
    refute Members.get(acme, bob.id).enabled

    assert {:error, {:live_redirect, %{to: "/admin/realms/acme/users"}}} =
             view |> element("#remove-user") |> render_click()

    assert Members.get(acme, bob.id) == nil
    assert Users.list(acme) == []
  end

  test "admins can't lock themselves out", %{conn: conn, master: master, root: root} do
    {:ok, view, _html} = live(admin(conn), "/admin/realms/master/users/#{root.id}")
    view |> element("#toggle-enabled") |> render_click()
    assert Members.get(master, root.id).enabled
  end

  test "clients: create, see the secret once, add roles, delete", %{conn: conn, acme: acme} do
    conn = admin(conn)
    {:ok, view, _html} = live(conn, "/admin/realms/acme/clients")

    result =
      view
      |> form("#client-form",
        client: %{
          client_id: "crm-portal",
          kind: "confidential",
          redirect_uris: "https://crm.test/cb\n"
        }
      )
      |> render_submit()

    {:error, {:live_redirect, %{to: path}}} = result
    assert path == "/admin/realms/acme/clients/crm-portal"
    {:ok, view, html} = follow_redirect(result, conn)
    assert html =~ "client-secret"
    assert Clients.get(acme, "crm-portal").redirect_uris == ["https://crm.test/cb"]

    view |> form("#client-role-form", role: %{name: "viewer"}) |> render_submit()
    assert [%{name: "viewer"}] = Roles.list(acme, Clients.get(acme, "crm-portal"))

    view
    |> form("#client-settings-form",
      client: %{name: "CRM", redirect_uris: "https://crm.test/a\nhttps://crm.test/b"}
    )
    |> render_submit()

    assert Clients.get(acme, "crm-portal").redirect_uris == [
             "https://crm.test/a",
             "https://crm.test/b"
           ]

    {:ok, view, html} = live(conn, path)
    refute html =~ "client-secret"
    view |> element("#rotate-secret") |> render_click()
    assert has_element?(view, "#client-secret")

    view |> element("#delete-client") |> render_click()
    assert Clients.get(acme, "crm-portal") == nil
  end

  test "roles and groups pages", %{conn: conn, acme: acme} do
    conn = admin(conn)
    {:ok, view, _html} = live(conn, "/admin/realms/acme/roles")
    view |> form("#role-form", role: %{name: "editor"}) |> render_submit()
    view |> form("#role-form", role: %{name: "viewer"}) |> render_submit()
    editor = Roles.get_by_name(acme, nil, "editor")
    viewer = Roles.get_by_name(acme, nil, "viewer")
    view |> form("#composite-form-#{editor.id}", child_id: viewer.id) |> render_submit()
    assert [%{name: "viewer"}] = Roles.composites(editor)

    {:ok, view, _html} = live(conn, "/admin/realms/acme/groups")
    view |> form("#group-form", group: %{name: "staff", default: "true"}) |> render_submit()
    [staff] = Groups.list(acme)
    assert staff.default
    view |> form("#group-role-form-#{staff.id}", role_id: editor.id) |> render_submit()
    assert [%{name: "editor"}] = Groups.roles(staff)
  end

  test "sessions page ends sessions", %{conn: conn, acme: acme} do
    ada = user_fixture(%{email: "ada@example.com"}, [acme])
    _ada_conn = sign_in(build_conn(), "acme", ada.email)
    {:ok, view, html} = live(admin(conn), "/admin/realms/acme/sessions")
    assert html =~ "ada@example.com"
    [session] = Realms.Sessions.list(acme)
    view |> element("#sessions button[phx-value-id='#{session.id}']") |> render_click()
    assert Realms.Sessions.list(acme) == []
  end
end
