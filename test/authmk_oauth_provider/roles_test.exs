defmodule AuthmkOAuthProvider.RolesTest do
  # Roles and groups in a realm, and the roles they put in access tokens.
  use AuthmkOAuthProviderWeb.ConnCase, async: true

  import AuthmkOAuthProvider.RealmsFixtures
  import AuthmkOAuthProviderWeb.OIDCHelpers
  import AuthmkOAuthProvider.DataCase, only: [errors_on: 1]

  alias AuthmkOAuthProvider.{Clients, Groups, Roles}
  alias AuthmkOAuthProvider.Realms.Members

  @redirect "https://app.test/callback"

  setup do
    realm = realm_fixture(name: "acme")
    other = realm_fixture(name: "globex")
    ada = user_fixture(%{email: "ada@example.com"}, [realm])
    {:ok, client} = Clients.create(realm, %{client_id: "grafana-web", redirect_uris: [@redirect]})
    %{realm: realm, other: other, ada: ada, client: client}
  end

  defp role!(realm, name, attrs \\ %{}, client \\ nil) do
    {:ok, role} = Roles.create(realm, Map.put(attrs, :name, name), client)
    role
  end

  test "a member holds direct, group, parent group, default, and composite roles", %{
    realm: realm,
    ada: ada,
    client: client
  } do
    admin = role!(realm, "admin")
    viewer = role!(realm, "viewer")
    editor = role!(realm, "editor")
    _offline = role!(realm, "offline_access", %{default: true})
    grafana_admin = role!(realm, "Admin", %{}, client)
    _unused = role!(realm, "unused")

    :ok = Roles.add_composite(admin, editor)
    :ok = Roles.add_composite(editor, viewer)
    # A cycle doesn't loop.
    :ok = Roles.add_composite(viewer, admin)

    {:ok, staff} = Groups.create(realm, %{name: "staff"})
    {:ok, ops} = Groups.create(realm, %{name: "ops"}, staff)
    :ok = Groups.grant(staff, grafana_admin)
    :ok = Groups.join(ops, ada.id)
    assert Groups.path(ops, Groups.list(realm)) == "/staff/ops"

    assert Roles.effective(realm, ada.id) == %{
             realm: ["offline_access"],
             clients: %{"grafana-web" => ["Admin"]}
           }

    :ok = Roles.grant(realm, ada.id, viewer)

    assert Roles.effective(realm, ada.id).realm ==
             ["admin", "editor", "offline_access", "viewer"]
  end

  test "names are unique per realm and per client, and realms don't mix", %{
    realm: realm,
    other: other,
    ada: ada,
    client: client
  } do
    role = role!(realm, "admin")
    assert {:error, changeset} = Roles.create(realm, %{name: "admin"})
    assert "has already been taken" in errors_on(changeset).name
    assert {:ok, _client_role} = Roles.create(realm, %{name: "admin"}, client)
    assert {:ok, foreign} = Roles.create(other, %{name: "admin"})

    assert {:error, :invalid} = Roles.grant(realm, ada.id, foreign)
    assert {:error, :invalid} = Roles.add_composite(role, foreign)
    assert Roles.get(other, role.id) == nil

    {:ok, _group} = Groups.create(realm, %{name: "staff"})
    assert {:error, changeset} = Groups.create(realm, %{name: "staff"})
    assert "has already been taken" in errors_on(changeset).name
    assert {:error, changeset} = Groups.create(realm, %{name: "a/b"})
    assert errors_on(changeset).name != []
  end

  test "joining a realm puts users in its default groups; leaving clears roles and groups", %{
    realm: realm,
    client: client
  } do
    {:ok, everyone} = Groups.create(realm, %{name: "everyone", default: true})
    role = role!(realm, "admin")
    :ok = Groups.grant(everyone, role_viewer = role!(realm, "viewer", %{}, client))

    bob = user_fixture(%{email: "bob@example.com"}, [])
    {:ok, _member} = Members.add(realm, bob.id)
    :ok = Roles.grant(realm, bob.id, role)
    assert Groups.member_ids(everyone) == [bob.id]
    assert Roles.effective(realm, bob.id).clients == %{"grafana-web" => [role_viewer.name]}

    {:ok, _member} = Members.remove(realm, bob.id)
    assert Groups.member_ids(everyone) == []
    assert Roles.user_roles(realm, bob.id) == []
  end

  test "access tokens list the roles with the roles scope", %{
    conn: conn,
    realm: realm,
    ada: ada,
    client: client
  } do
    :ok = Roles.grant(realm, ada.id, role!(realm, "admin"))
    :ok = Roles.grant(realm, ada.id, role!(realm, "Editor", %{}, client))
    conn = sign_in(conn, "acme", ada.email)

    access =
      claims(tokens(conn, "acme", client, @redirect, scope: "openid roles")["access_token"])

    assert access["realm_access"] == %{"roles" => ["admin"]}
    assert access["resource_access"] == %{"grafana-web" => %{"roles" => ["Editor"]}}

    access = claims(tokens(conn, "acme", client, @redirect, scope: "openid")["access_token"])
    refute Map.has_key?(access, "realm_access")
  end
end
