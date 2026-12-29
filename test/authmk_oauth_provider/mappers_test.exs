defmodule AuthmkOAuthProvider.MappersTest do
  # Claim mappers: what they add to ID tokens, access tokens, and user info.
  use AuthmkOAuthProviderWeb.ConnCase, async: true

  import AuthmkOAuthProvider.RealmsFixtures
  import AuthmkOAuthProviderWeb.OIDCHelpers
  import AuthmkOAuthProvider.DataCase, only: [errors_on: 1]

  alias AuthmkOAuthProvider.{Clients, Groups, Mappers}
  alias AuthmkOAuthProvider.Realms.Profile

  @redirect "https://app.test/callback"

  setup do
    realm = realm_fixture(name: "acme")
    ada = user_fixture(%{email: "ada@example.com"}, [realm])
    {:ok, client} = Clients.create(realm, %{client_id: "grafana-web", redirect_uris: [@redirect]})
    {:ok, other} = Clients.create(realm, %{client_id: "wiki-portal", redirect_uris: [@redirect]})
    %{realm: realm, ada: ada, client: client, other: other}
  end

  defp mapper!(realm, attrs, client \\ nil) do
    {:ok, mapper} = Mappers.create(realm, attrs, client)
    mapper
  end

  test "mappers put attributes, values, groups, and audiences in tokens", %{
    conn: conn,
    realm: realm,
    ada: ada,
    client: client,
    other: other
  } do
    {:ok, _attribute} = Profile.create_attribute(realm, %{name: "department"})
    {:ok, _values} = Profile.put(realm, ada.id, :admin, %{"department" => "Research"})
    {:ok, staff} = Groups.create(realm, %{name: "staff"})
    {:ok, ops} = Groups.create(realm, %{name: "ops"}, staff)
    :ok = Groups.join(ops, ada.id)

    mapper!(realm, %{
      name: "dept",
      kind: :user_attribute,
      attribute: "department",
      claim: "org.dept"
    })

    mapper!(realm, %{name: "tier", kind: :hardcoded, claim: "org.tier", value: "gold"})

    mapper!(realm, %{
      name: "mail",
      kind: :user_attribute,
      attribute: "email",
      claim: "mail",
      access_token: false
    })

    mapper!(realm, %{
      name: "groups",
      kind: :group_membership,
      claim: "groups",
      full_path: true,
      scope: "profile"
    })

    # The client's own win over the realm's, and only it gets them.
    mapper!(
      realm,
      %{name: "tier", kind: :hardcoded, claim: "org.tier", value: "platinum"},
      client
    )

    mapper!(realm, %{name: "api", kind: :audience, value: "https://api.test"}, client)

    conn = sign_in(conn, "acme", ada.email)
    tokens = tokens(conn, "acme", client, @redirect, scope: "openid profile")
    access = claims(tokens["access_token"])
    id = claims(tokens["id_token"])

    assert access["org"] == %{"dept" => "Research", "tier" => "platinum"}
    assert access["groups"] == ["/staff/ops"]
    assert access["aud"] == ["grafana-web", "https://api.test"]
    refute Map.has_key?(access, "mail")
    assert id["mail"] == "ada@example.com"
    assert id["org"]["tier"] == "platinum"
    assert id["aud"] == "grafana-web"

    userinfo =
      build_conn()
      |> put_req_header("authorization", "Bearer " <> tokens["access_token"])
      |> get(protocol("acme", "userinfo"))
      |> json_response(200)

    assert userinfo["mail"] == "ada@example.com"

    # Without the profile scope, no groups; another client gets the realm's.
    access = claims(tokens(conn, "acme", other, @redirect, scope: "openid")["access_token"])
    refute Map.has_key?(access, "groups")
    assert access["org"]["tier"] == "gold"
    assert access["aud"] == "wiki-portal"
  end

  test "mappers are checked", %{realm: realm, client: client} do
    {:error, changeset} =
      Mappers.create(realm, %{name: "x", kind: :hardcoded, claim: "sub", value: "1"})

    assert errors_on(changeset).claim == ["is a protocol claim"]

    {:error, changeset} = Mappers.create(realm, %{name: "x", kind: :user_attribute, claim: "a"})
    assert errors_on(changeset).attribute == ["can't be blank"]

    {:error, changeset} =
      Mappers.create(realm, %{name: "x", kind: :hardcoded, claim: "a", value: "1", scope: "nope"})

    assert errors_on(changeset).scope == ["is invalid"]

    {:error, changeset} =
      Mappers.create(realm, %{
        name: "x",
        kind: :hardcoded,
        claim: "a",
        value: "1",
        id_token: false,
        access_token: false
      })

    assert errors_on(changeset).id_token != []

    mapper!(realm, %{name: "x", kind: :hardcoded, claim: "a", value: "1"})

    {:error, changeset} =
      Mappers.create(realm, %{name: "x", kind: :hardcoded, claim: "b", value: "1"})

    assert errors_on(changeset).name == ["has already been taken"]
    # The same name is free for a client.
    mapper!(realm, %{name: "x", kind: :hardcoded, claim: "a", value: "2"}, client)
  end
end
