defmodule AuthmkOAuthProvider.RealmsTest do
  use AuthmkOAuthProvider.DataCase, async: true

  import AuthmkOAuthProvider.RealmsFixtures
  import Ecto.Query, only: [from: 2]

  alias Authmk.Plugins.{JWT, OAuthProvider}
  alias AuthmkOAuthProvider.{Auth, Realms}
  alias AuthmkOAuthProvider.Realms.{Lockouts, Members, Realm, Resolver}

  test "the master realm is created once" do
    assert {:ok, %Realm{name: "master"} = master} = Realms.ensure_master()
    assert {:ok, ^master} = Realms.ensure_master()
    assert Realms.get_by_name("MASTER") == master

    assert {:error, changeset} = Realms.update(master, %{name: "other", enabled: false})
    assert %{name: [_], enabled: [_]} = errors_on(changeset)
    assert Realms.delete(master) == {:error, :master_realm}
  end

  test "a realm is an organization with default policies" do
    realm = realm_fixture(name: "Acme", display_name: "Acme Inc.")

    assert realm.name == "acme"
    assert Realms.get(realm.id) == realm
    assert Realms.get("not-a-uuid") == nil
    assert Realms.list() |> Enum.map(& &1.name) == ["acme"]

    organization = Authmk.Store.get_by(Realms.ctx(), :organization, id: realm.id)
    assert organization.slug == "acme"
    assert organization.name == "Acme Inc."

    assert Realms.password_policy(realm).min_length == 8
    assert Realms.brute_force_policy(realm).enabled
  end

  test "realm names are unique, lowercase path segments" do
    realm_fixture(name: "acme")

    assert {:error, changeset} = Realms.create(%{name: "acme"})
    assert %{name: ["has already been taken"]} = errors_on(changeset)

    for name <- ["", "-acme", "acme-", "a/b", "a b", String.duplicate("a", 65)] do
      assert {:error, changeset} = Realms.create(%{name: name})
      assert %{name: [_]} = errors_on(changeset), "accepted #{inspect(name)}"
    end

    assert {:error, changeset} = Realms.create(%{name: "x", frontend_url: "https://x.test/"})
    assert %{frontend_url: [_]} = errors_on(changeset)

    assert {:error, changeset} = Realms.create(%{name: "x", frontend_url: "ftp://x.test"})
    assert %{frontend_url: [_]} = errors_on(changeset)
  end

  test "renaming a realm renames its organization" do
    realm = realm_fixture(name: "acme")

    assert {:ok, realm} = Realms.update(realm, %{name: "globex", display_name: "Globex"})
    organization = Authmk.Store.get_by(Realms.ctx(), :organization, id: realm.id)
    assert {organization.slug, organization.name} == {"globex", "Globex"}

    assert {:ok, realm} = Realms.update(realm, %{enabled: false})
    refute realm.enabled
  end

  test "policies are validated" do
    realm = realm_fixture()

    assert {:error, changeset} =
             Realms.update_password_policy(realm, %{min_length: 20, max_length: 10})

    assert %{max_length: [_]} = errors_on(changeset)

    assert {:error, changeset} = Realms.update_password_policy(realm, %{min_length: 4})
    assert %{min_length: [_]} = errors_on(changeset)

    assert {:error, changeset} = Realms.update_brute_force_policy(realm, %{max_failures: 0})
    assert %{max_failures: [_]} = errors_on(changeset)
  end

  test "deleting a realm removes its memberships, clients, and keys, not its users" do
    realm = realm_fixture()
    other = realm_fixture()
    user = user_fixture(%{}, [realm, other])

    {:ok, client} =
      OAuthProvider.create_client(Auth, %{"redirect_uris" => ["https://app.test/cb"]},
        tenant: realm.id
      )

    {:ok, _token} = JWT.sign_claims(%{Realms.ctx() | tenant: realm.id}, %{"sub" => "x"})

    assert :ok = Realms.delete(realm)

    assert Realms.get(realm.id) == nil
    refute OAuthProvider.public_client(Auth, client.client_id, tenant: realm.id)
    keys = Authmk.Store.module(Realms.ctx(), :jwks)
    assert Repo.aggregate(from(key in keys, where: key.tenant == ^realm.id), :count) == 0
    assert Repo.aggregate(from(key in keys, where: key.tenant == ^other.id), :count) == 3
    assert Members.get(realm, user.id) == nil
    assert Members.get(other, user.id)
    assert Authmk.Testing.get_user_by(Auth, id: user.id)
  end

  test "a realm's URLs follow its frontend URL" do
    realm = realm_fixture(name: "acme")
    ctx = %{Realms.ctx() | tenant: realm.id}

    assert Resolver.issuer(ctx) == "http://localhost:4002/realms/acme"
    assert Resolver.login_page(ctx) == "http://localhost:4002/realms/acme/login"

    {:ok, _realm} = Realms.update(realm, %{frontend_url: "https://login.acme.test"})
    assert Resolver.issuer(ctx) == "https://login.acme.test/realms/acme"
    assert Resolver.consent_page(ctx) == "https://login.acme.test/realms/acme/consent"

    # Outside any realm.
    assert Resolver.issuer(Realms.ctx()) == "http://localhost:4002/auth"
    assert Resolver.login_page(Realms.ctx()) == "/"
    assert Resolver.tenant(%Plug.Conn{}) == nil
  end

  test "members can be turned off without leaving the realm" do
    realm = realm_fixture()
    user = user_fixture(%{}, [realm])

    assert Members.access?(user, realm.id, nil)
    assert {:ok, _member} = Members.set_enabled(realm, user.id, false)
    refute Members.access?(user, realm.id, nil)
    assert Members.get(realm, user.id)

    assert {:ok, _member} = Members.remove(realm, user.id)
    assert Members.set_enabled(realm, user.id, true) == {:error, :not_member}
  end

  describe "lockouts" do
    setup do
      realm = realm_fixture()
      %{realm: realm, user: user_fixture(%{}, [realm])}
    end

    test "grow with each round of failures, up to the maximum", %{realm: realm, user: user} do
      {:ok, _policy} =
        Realms.update_brute_force_policy(realm, %{
          max_failures: 2,
          wait_increment: 60,
          max_wait: 90
        })

      :ok = Lockouts.record_failure(realm, user.id)
      refute Lockouts.locked?(realm, user.id)

      :ok = Lockouts.record_failure(realm, user.id)
      assert Lockouts.locked?(realm, user.id)
      failure = Lockouts.get(realm, user.id)
      assert DateTime.diff(failure.locked_until, failure.last_failure_at) == 60

      for _ <- 1..2, do: :ok = Lockouts.record_failure(realm, user.id)
      failure = Lockouts.get(realm, user.id)
      assert DateTime.diff(failure.locked_until, failure.last_failure_at) == 90
      assert failure.temporary_lockouts == 2

      :ok = Lockouts.unlock(realm, user.id)
      refute Lockouts.locked?(realm, user.id)
    end

    test "become permanent after the allowed temporary ones", %{realm: realm, user: user} do
      {:ok, _policy} =
        Realms.update_brute_force_policy(realm, %{
          max_failures: 1,
          permanent_lockout: true,
          max_temporary_lockouts: 1
        })

      :ok = Lockouts.record_failure(realm, user.id)
      refute Lockouts.get(realm, user.id).permanently_locked

      :ok = Lockouts.record_failure(realm, user.id)
      assert Lockouts.get(realm, user.id).permanently_locked
      assert Lockouts.locked?(realm, user.id)
    end

    test "start again after the reset time", %{realm: realm, user: user} do
      {:ok, _policy} =
        Realms.update_brute_force_policy(realm, %{max_failures: 2, failure_reset: 60})

      :ok = Lockouts.record_failure(realm, user.id)

      long_ago = DateTime.add(DateTime.utc_now(:second), -120)
      Lockouts.get(realm, user.id) |> change(last_failure_at: long_ago) |> Repo.update!()

      :ok = Lockouts.record_failure(realm, user.id)
      assert Lockouts.get(realm, user.id).failures == 1
      refute Lockouts.locked?(realm, user.id)
    end

    test "are off when the policy is", %{realm: realm, user: user} do
      {:ok, _policy} = Realms.update_brute_force_policy(realm, %{enabled: false})
      :ok = Lockouts.record_failure(realm, user.id)
      assert Lockouts.get(realm, user.id) == nil
    end
  end
end
