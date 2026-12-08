defmodule AuthmkOAuthProviderWeb.ComponentsTest do
  use ExUnit.Case, async: true

  import Phoenix.Component
  import Phoenix.LiveViewTest

  alias AuthmkOAuthProviderWeb.{CoreComponents, Layouts}

  defp find(html, selector), do: html |> LazyHTML.from_fragment() |> LazyHTML.query(selector)
  defp count(html, selector), do: Enum.count(find(html, selector))

  describe "button/1" do
    test "variants, sizes, and links" do
      assigns = %{}

      html =
        rendered_to_string(~H"""
        <CoreComponents.button id="a" variant="primary" type="submit">Save changes</CoreComponents.button>
        <CoreComponents.button id="b" variant="error" size="sm" wide>Delete</CoreComponents.button>
        <CoreComponents.button id="c">Soft</CoreComponents.button>
        <CoreComponents.button id="d" variant="outline" href="/x">Cancel</CoreComponents.button>
        """)

      assert count(html, "button#a.btn.btn-primary[type=submit]") == 1
      assert count(html, "button#b.btn-error.btn-sm.w-full") == 1
      assert count(html, "button#c.btn-soft") == 1
      assert count(html, "a#d.btn-outline[href='/x']") == 1
    end
  end

  test "alert/1 per kind" do
    for {kind, role, icon} <- [
          {:info, "status", "lucide-info"},
          {:success, "status", "lucide-circle-check"},
          {:warning, "status", "lucide-triangle-alert"},
          {:error, "alert", "lucide-circle-alert"}
        ] do
      html =
        render_component(&CoreComponents.alert/1,
          kind: kind,
          id: "msg",
          title: "Title",
          inner_block: [%{inner_block: fn _, _ -> "Body" end}]
        )

      assert count(html, "div#msg.alert-#{kind}[role=#{role}]") == 1
      assert count(html, "span.#{icon}") == 1
    end
  end

  test "input/1 for each type, with errors" do
    assigns = %{}

    html =
      rendered_to_string(~H"""
      <CoreComponents.input id="t" name="t" value="v" label="Text" errors={["is wrong"]} />
      <CoreComponents.input id="h" name="h" type="hidden" value="x" />
      <CoreComponents.input id="c" name="c" type="checkbox" value="true" label="Check" />
      <CoreComponents.input id="s" name="s" type="select" options={[A: "a"]} prompt="Pick" value="a" />
      <CoreComponents.input id="ta" name="ta" type="textarea" value="long" errors={["bad"]} />
      """)

    assert count(html, "input#t.input-error") == 1
    assert count(html, "input#h[type=hidden]") == 1
    assert count(html, "input#c[type=checkbox][checked]") == 1
    assert count(html, "select#s option") == 2
    assert count(html, "textarea#ta.textarea-error") == 1
    assert count(html, "p.text-error") == 2

    form = to_form(%{"email" => "a@b.c"}, as: :user, errors: [email: {"is taken", []}])

    html =
      render_component(&CoreComponents.input/1,
        field: form[:email],
        type: "email",
        label: "Email"
      )

    assert count(html, "input#user_email[name='user[email]'][value='a@b.c']") == 1
  end

  test "header/1, table/1, list/1" do
    assigns = %{rows: [%{id: 1, name: "One"}, %{id: 2, name: "Two"}]}

    html =
      rendered_to_string(~H"""
      <CoreComponents.header>
        Clients
        <:subtitle>All of them</:subtitle>
        <:actions><button>New</button></:actions>
      </CoreComponents.header>
      <CoreComponents.table id="rows" rows={@rows} row_id={&"row-#{&1.id}"}>
        <:col :let={row} label="Name">{row.name}</:col>
        <:action :let={row}><a href={"/#{row.id}"}>Edit</a></:action>
      </CoreComponents.table>
      <CoreComponents.list>
        <:item title="Realm">acme</:item>
      </CoreComponents.list>
      """)

    assert count(html, "header h1") == 1
    assert count(html, "tbody#rows tr") == 2
    assert count(html, "tr#row-2 a[href='/2']") == 1
    assert count(html, "ul.list li") == 1
  end

  test "flash/1 and translate_errors/2" do
    html = render_component(&CoreComponents.flash/1, kind: :info, flash: %{"info" => "Saved"})
    assert count(html, "#flash-info[role=alert]") == 1

    assert CoreComponents.translate_errors([name: {"can't be blank", []}], :name) == [
             "can't be blank"
           ]

    assert CoreComponents.translate_error({"%{count} things", [count: 2]}) == "2 things"
  end

  describe "layouts" do
    test "auth/1: realm name, skip link, main landmark" do
      assigns = %{}

      html =
        rendered_to_string(~H"""
        <Layouts.auth flash={%{}} realm_name="Acme">
          <p id="inside">Hi</p>
        </Layouts.auth>
        """)

      assert count(html, "#realm-name") == 1
      assert count(html, "a[href='#main-content']") == 1
      assert count(html, "main#main-content #inside") == 1
      assert count(html, "#theme-toggle") == 1
    end

    test "console/1: navigation, account menu, density" do
      assigns = %{
        nav: [
          {"Clients", "/admin/clients", "lucide-boxes", true},
          {"Users", "/admin/users", "lucide-users", false}
        ]
      }

      html =
        rendered_to_string(~H"""
        <Layouts.console flash={%{}} title="Clients" product="Acme" nav={@nav} density="compact">
          <:actions><button id="new">New</button></:actions>
          <:account><a id="sign-out" href="/out">Sign out</a></:account>
          <p id="inside">Content</p>
        </Layouts.console>
        """)

      assert count(html, ".drawer[data-density=compact]") == 1
      assert count(html, "nav a.menu-active[aria-current=page]") == 1
      assert count(html, "nav li") == 2
      assert count(html, "#account-menu #sign-out") == 1
      assert count(html, "header #new") == 1
      assert count(html, "label[for=console-drawer][aria-label]") >= 1
    end

    test "app/1" do
      assigns = %{}
      html = rendered_to_string(~H"<Layouts.app flash={%{}}>
  <p id=\"inside\">x</p>
</Layouts.app>")
      assert count(html, "main #inside") == 1
    end
  end
end
