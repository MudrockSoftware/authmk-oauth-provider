defmodule AuthmkOAuthProviderWeb.Admin.MapperSection do
  @moduledoc """
  Claim mappers in the admin console: the list and form shared by the
  realm's mappers page and each client's page, and the events behind them
  (`handle/3`, from the page's `handle_event/3`).
  """

  use AuthmkOAuthProviderWeb, :html

  import Phoenix.LiveView, only: [put_flash: 3]

  alias AuthmkOAuthProvider.{Mappers, Scopes}
  alias AuthmkOAuthProviderWeb.Admin.Console

  @blank %{
    "name" => "",
    "kind" => "user_attribute",
    "scope" => "",
    "claim" => "",
    "attribute" => "",
    "value" => "",
    "multivalued" => "false",
    "full_path" => "false",
    "id_token" => "true",
    "access_token" => "true"
  }

  @doc "Puts the mappers of the realm (or of `client`) and a blank form in the socket."
  @spec assign_mappers(Phoenix.LiveView.Socket.t(), map() | nil) :: Phoenix.LiveView.Socket.t()
  def assign_mappers(socket, client \\ nil) do
    socket
    |> assign(:mappers, Mappers.list(socket.assigns.realm, client))
    |> assign(:mapper_form, to_form(@blank, as: :mapper))
  end

  @doc """
  Handles the section's events (`mapper_change`, `mapper_create`,
  `mapper_delete`) for the realm, or for `client`.
  """
  @spec handle(String.t(), map(), Phoenix.LiveView.Socket.t(), map() | nil) ::
          {:noreply, Phoenix.LiveView.Socket.t()}
  def handle(event, params, socket, client \\ nil)

  def handle("mapper_change", %{"mapper" => params}, socket, _client),
    do: {:noreply, assign(socket, :mapper_form, to_form(params, as: :mapper))}

  def handle("mapper_create", %{"mapper" => params}, socket, client) do
    params = Map.update(params, "scope", nil, &if(&1 == "", do: nil, else: &1))

    case Mappers.create(socket.assigns.realm, params, client) do
      {:ok, mapper} ->
        :ok = Console.audit(socket, "mapper.created", audit(mapper, client))

        {:noreply,
         socket
         |> put_flash(:info, gettext("Mapper %{name} created.", name: mapper.name))
         |> assign_mappers(client)}

      {:error, changeset} ->
        {:noreply,
         socket
         |> put_flash(:error, Console.error_text(changeset))
         |> assign(:mapper_form, to_form(params, as: :mapper))}
    end
  end

  def handle("mapper_delete", %{"id" => id}, socket, client) do
    with %{} = mapper <- Mappers.get(socket.assigns.realm, id),
         true <- mapper.oauth_client_id == (client && client.id) do
      {:ok, _mapper} = Mappers.delete(mapper)
      :ok = Console.audit(socket, "mapper.deleted", audit(mapper, client))
    end

    {:noreply, assign_mappers(socket, client)}
  end

  defp audit(mapper, nil), do: %{mapper: mapper.name}
  defp audit(mapper, client), do: %{mapper: mapper.name, client_id: client.client_id}

  @doc "A mapper kind's name."
  @spec kind_label(atom()) :: String.t()
  def kind_label(:user_attribute), do: gettext("User attribute")
  def kind_label(:hardcoded), do: gettext("Fixed value")
  def kind_label(:group_membership), do: gettext("Group membership")
  def kind_label(:audience), do: gettext("Audience")

  attr :mappers, :list, required: true
  attr :form, Phoenix.HTML.Form, required: true

  @doc "The mappers, each with a delete button, and the form for a new one."
  def section(assigns) do
    assigns = assign(assigns, :kind, assigns.form[:kind].value || "user_attribute")

    ~H"""
    <div class="grid gap-6 lg:grid-cols-[2fr_1fr]">
      <div>
        <ul id="mappers" class="divide-y divide-base-300">
          <li
            :for={mapper <- @mappers}
            id={"mapper-#{mapper.id}"}
            class="flex items-start justify-between gap-2 py-3"
          >
            <div class="min-w-0 space-y-1">
              <div class="flex flex-wrap items-center gap-2">
                <span class="font-medium">{mapper.name}</span>
                <span class="badge badge-sm badge-outline">{kind_label(mapper.kind)}</span>
                <span :if={mapper.scope} class="badge badge-sm badge-ghost">
                  {gettext("scope %{scope}", scope: mapper.scope)}
                </span>
              </div>
              <p class="break-all font-mono text-sm text-base-content/70">{summary(mapper)}</p>
              <p class="text-xs text-base-content/70">{targets(mapper)}</p>
            </div>
            <.button
              size="sm"
              variant="ghost"
              phx-click="mapper_delete"
              phx-value-id={mapper.id}
              data-confirm={gettext("Delete the mapper %{name}?", name: mapper.name)}
              aria-label={gettext("Delete %{name}", name: mapper.name)}
            >
              <.icon name="lucide-trash-2" class="size-4" />
            </.button>
          </li>
        </ul>
        <p :if={@mappers == []} class="py-6 text-center text-sm text-base-content/70">
          {gettext("No mappers yet.")}
        </p>
      </div>

      <.form
        for={@form}
        id="mapper-form"
        phx-change="mapper_change"
        phx-submit="mapper_create"
        class="space-y-1"
      >
        <h3 class="font-medium">{gettext("New mapper")}</h3>
        <.input field={@form[:name]} label={gettext("Name")} required />
        <.input
          field={@form[:kind]}
          type="select"
          label={gettext("Kind")}
          options={Enum.map(AuthmkOAuthProvider.Mappers.Mapper.kinds(), &{kind_label(&1), &1})}
        />
        <.input
          :if={@kind != "audience"}
          field={@form[:claim]}
          label={gettext("Claim name")}
          placeholder="department"
        />
        <.input
          :if={@kind == "user_attribute"}
          field={@form[:attribute]}
          label={gettext("User attribute")}
          placeholder="email, name, username, or a profile attribute"
        />
        <.input
          :if={@kind in ["hardcoded", "audience"]}
          field={@form[:value]}
          label={if @kind == "audience", do: gettext("Audience"), else: gettext("Value")}
        />
        <.input
          :if={@kind == "user_attribute"}
          field={@form[:multivalued]}
          type="checkbox"
          label={gettext("Every value, as a list")}
        />
        <.input
          :if={@kind == "group_membership"}
          field={@form[:full_path]}
          type="checkbox"
          label={gettext("Full group paths")}
        />
        <.input
          field={@form[:scope]}
          type="select"
          label={gettext("Only with the scope")}
          prompt={gettext("Always")}
          options={Scopes.all()}
        />
        <%= if @kind != "audience" do %>
          <.input
            field={@form[:id_token]}
            type="checkbox"
            label={gettext("In ID tokens and user info")}
          />
          <.input field={@form[:access_token]} type="checkbox" label={gettext("In access tokens")} />
        <% end %>
        <.button variant="primary" type="submit" wide>{gettext("Create mapper")}</.button>
      </.form>
    </div>
    """
  end

  defp summary(%{kind: :user_attribute} = mapper), do: "#{mapper.attribute} → #{mapper.claim}"
  defp summary(%{kind: :hardcoded} = mapper), do: "#{mapper.claim} = #{mapper.value}"

  defp summary(%{kind: :group_membership} = mapper),
    do: "#{gettext("groups")} → #{mapper.claim}"

  defp summary(%{kind: :audience} = mapper), do: "aud + #{mapper.value}"

  defp targets(mapper) do
    [
      mapper.id_token && gettext("ID token and user info"),
      mapper.access_token && gettext("access token")
    ]
    |> Enum.filter(& &1)
    |> Enum.join(", ")
  end
end
