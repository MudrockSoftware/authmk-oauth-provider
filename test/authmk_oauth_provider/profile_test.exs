defmodule AuthmkOAuthProvider.ProfileTest do
  use AuthmkOAuthProvider.DataCase, async: true

  import AuthmkOAuthProvider.RealmsFixtures

  alias AuthmkOAuthProvider.Realms.{Members, Profile, UserAttribute}

  setup do
    realm = realm_fixture()
    %{realm: realm, user: user_fixture(%{}, [realm])}
  end

  defp attribute(realm, attrs) do
    {:ok, attribute} = Profile.create_attribute(realm, Map.new(attrs))
    attribute
  end

  describe "attributes" do
    test "are kept in order, with their options", %{realm: realm} do
      attribute(realm, name: "department", option_values: ["Sales", "Support"])
      attribute(realm, name: "phone")

      assert [department, phone] = Profile.attributes(realm)
      assert {department.position, phone.position} == {0, 1}
      assert Enum.map(department.options, & &1.value) == ["Sales", "Support"]

      assert {:ok, department} =
               Profile.update_attribute(department, %{option_values: ["Support"]})

      assert Enum.map(department.options, & &1.value) == ["Support"]
      assert Profile.get_attribute(realm, "DEPARTMENT").id == department.id
    end

    test "have unique, safe names", %{realm: realm} do
      attribute(realm, name: "department")
      other = realm_fixture()

      assert {:error, changeset} = Profile.create_attribute(realm, %{name: "Department"})
      assert %{name: ["has already been taken"]} = errors_on(changeset)
      assert {:ok, _attribute} = Profile.create_attribute(other, %{name: "department"})

      for name <- ["email", "Username", "1st", "a b", "a/b", String.duplicate("a", 65)] do
        assert {:error, changeset} = Profile.create_attribute(realm, %{name: name})
        assert %{name: [_]} = errors_on(changeset), "accepted #{inspect(name)}"
      end
    end

    test "check their validators", %{realm: realm} do
      attrs = %{
        name: "code",
        min_length: 10,
        max_length: 5,
        min_value: 3,
        max_value: 1,
        pattern: "a)|(b",
        option_values: ["x", "x"]
      }

      assert {:error, changeset} = Profile.create_attribute(realm, attrs)

      assert %{max_length: [_], max_value: [_], pattern: [_], option_values: [_]} =
               errors_on(changeset)
    end
  end

  describe "values" do
    test "are checked against the attribute", %{realm: realm} do
      attribute(realm, name: "email2", kind: :email)
      attribute(realm, name: "homepage", kind: :url)
      attribute(realm, name: "age", kind: :integer, min_value: 18, max_value: 150)
      attribute(realm, name: "birthday", kind: :date)
      attribute(realm, name: "team", option_values: ["red", "blue"])
      attribute(realm, name: "code", pattern: "[A-Z]{3}", pattern_error: "Use three capitals")
      attribute(realm, name: "nickname", min_length: 2, max_length: 5)

      bad = %{
        "email2" => "nope",
        "homepage" => "javascript:alert(1)",
        "age" => "12",
        "birthday" => "2000-02-30",
        "team" => "green",
        "code" => "ABCD",
        "nickname" => "x",
        "unknown" => "x"
      }

      assert {:error, errors} = Profile.validate(realm, :admin, bad)

      assert errors == %{
               "email2" => ["must be an email address"],
               "homepage" => ["must be an http or https URL"],
               "age" => ["must be at least 18"],
               "birthday" => ["must be a date (YYYY-MM-DD)"],
               "team" => ["is not one of the allowed values"],
               "code" => ["Use three capitals"],
               "nickname" => ["must be at least 2 characters"],
               "unknown" => ["is not an attribute of this realm"]
             }

      good = %{
        "email2" => "ada@example.com",
        "homepage" => "https://ada.example.com",
        "age" => " 036 ",
        "birthday" => "1815-12-10",
        "team" => "red",
        "code" => "ABC",
        "nickname" => "Ada"
      }

      assert {:ok, values} = Profile.validate(realm, :admin, good)
      assert values["age"] == ["36"]
    end

    test "take one value unless multivalued, and no control characters", %{realm: realm} do
      attribute(realm, name: "single")
      attribute(realm, name: "many", multivalued: true)

      assert {:error, %{"single" => ["takes one value"]}} =
               Profile.validate(realm, :admin, %{"single" => ["a", "b"]})

      assert {:error, %{"many" => ["has repeated values"]}} =
               Profile.validate(realm, :admin, %{"many" => ["a", "a"]})

      assert {:error, %{"single" => ["must not contain control characters"]}} =
               Profile.validate(realm, :admin, %{"single" => "a\u0000b"})

      assert {:ok, %{"many" => ["a", "b"]}} =
               Profile.validate(realm, :admin, %{"many" => ["a", " ", "b"]})
    end

    test "follow each context's permissions", %{realm: realm} do
      attribute(realm, name: "employee_id", registration: :hidden, account: :read_only)
      attribute(realm, name: "phone", registration: :required, account: :optional)

      assert {:error, %{"phone" => ["is required"], "employee_id" => ["can't be set here"]}} =
               Profile.validate(realm, :registration, %{"employee_id" => "E1"})

      current = %{"employee_id" => ["E1"], "phone" => ["+1 555"]}

      assert {:error, %{"employee_id" => ["can't be changed here"]}} =
               Profile.validate(realm, :account, %{"employee_id" => "E2"}, current)

      # Sending a read-only value back unchanged is fine; others keep theirs.
      assert {:ok, ^current} =
               Profile.validate(realm, :account, %{"employee_id" => "E1"}, current)

      assert {:ok, %{"employee_id" => ["E2"]}} =
               Profile.validate(realm, :admin, %{"employee_id" => "E2", "phone" => ""}, current)
    end

    test "belong to the realm, and go when the user leaves it", %{realm: realm, user: user} do
      attribute(realm, name: "phone")
      attribute(realm, name: "tags", multivalued: true)
      other = realm_fixture()
      attribute(other, name: "phone")
      {:ok, _member} = Members.add(other, user.id)

      assert {:ok, _values} =
               Profile.put(realm, user.id, :admin, %{"phone" => "1", "tags" => ["b", "a"]})

      assert {:ok, _values} = Profile.put(other, user.id, :admin, %{"phone" => "2"})

      assert Profile.values(realm, user.id) == %{"phone" => ["1"], "tags" => ["b", "a"]}
      assert Profile.values(other, user.id) == %{"phone" => ["2"]}

      assert {:ok, _values} = Profile.put(realm, user.id, :admin, %{"tags" => []})
      assert Profile.values(realm, user.id) == %{"phone" => ["1"]}

      {:ok, _member} = Members.remove(realm, user.id)
      assert Profile.values(realm, user.id) == %{}
      assert Profile.values(other, user.id) == %{"phone" => ["2"]}
      assert Profile.put(realm, user.id, :admin, %{"phone" => "1"}) == {:error, :not_member}
    end

    test "go with their attribute", %{realm: realm, user: user} do
      phone = attribute(realm, name: "phone")
      {:ok, _values} = Profile.put(realm, user.id, :admin, %{"phone" => "1"})

      :ok = Profile.delete_attribute(phone)
      assert Profile.values(realm, user.id) == %{}
    end
  end

  test "patterns that backtrack too much don't match" do
    {:ok, regex} = UserAttribute.compile("(a+)+b")
    refute UserAttribute.matches?(regex, String.duplicate("a", 5_000) <> "c")
    assert UserAttribute.matches?(regex, "aab")
  end
end
