if Code.ensure_loaded?(Phoenix.LiveView) do
  defmodule Floe.Dashboard.WorkflowsLive do
    @moduledoc """
    LiveView for the workflows index page.

    Lists all workflow executions with filtering, search, and pagination.
    Configuration is injected via `Floe.Dashboard.Hooks` on_mount.
    """

    use Phoenix.LiveView

    alias Floe.Dashboard.Queries
    alias Floe.Dashboard.Components

    @impl true
    def mount(_params, _session, socket) do
      if connected?(socket) do
        schedule_refresh(socket.assigns.refresh_interval)
      end

      {:ok,
       socket
       |> assign(:page, 1)
       |> assign(:status_filter, nil)
       |> assign(:search, "")
       |> assign(:status_counts, %{})
       |> assign(:total, 0)
       |> assign(:executions, [])
       |> load_data()}
    end

    @impl true
    def handle_params(params, _uri, socket) do
      page = parse_int(params["page"], 1)
      status = if params["status"] in ["", nil], do: nil, else: params["status"]
      search = params["search"] || ""

      {:noreply,
       socket
       |> assign(:page, page)
       |> assign(:status_filter, status)
       |> assign(:search, search)
       |> load_data()}
    end

    @impl true
    def handle_event("filter", %{"status" => status}, socket) do
      status = if status == "", do: nil, else: status

      {:noreply,
       socket
       |> assign(:status_filter, status)
       |> assign(:page, 1)
       |> push_patch(to: build_path(socket.assigns.base_path, 1, status, socket.assigns.search))}
    end

    def handle_event("search", %{"search" => term}, socket) do
      {:noreply,
       socket
       |> assign(:search, term)
       |> assign(:page, 1)
       |> push_patch(
         to: build_path(socket.assigns.base_path, 1, socket.assigns.status_filter, term)
       )}
    end

    def handle_event("page", %{"page" => page}, socket) do
      page = parse_int(page, 1)

      {:noreply,
       socket
       |> assign(:page, page)
       |> push_patch(
         to:
           build_path(
             socket.assigns.base_path,
             page,
             socket.assigns.status_filter,
             socket.assigns.search
           )
       )}
    end

    def handle_event("navigate", %{"path" => path}, socket) do
      {:noreply, push_navigate(socket, to: path)}
    end

    @impl true
    def handle_info(:refresh, socket) do
      schedule_refresh(socket.assigns.refresh_interval)
      {:noreply, load_data(socket)}
    end

    @impl true
    def render(assigns) do
      total_pages = max(1, ceil(assigns.total / assigns.per_page))
      assigns = assign(assigns, :total_pages, total_pages)

      ~H"""
      <div style="font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; min-height: 100vh; background: #f9fafb; color: #111827;">
        <header style="background: white; border-bottom: 1px solid #e5e7eb; padding: 12px 24px;">
          <a href={@base_path} style="text-decoration: none; color: inherit;">
            <span style="font-size: 18px; font-weight: 700; letter-spacing: -0.5px;">Floe</span>
            <span style="font-size: 14px; color: #6b7280; margin-left: 6px;">Dashboard</span>
          </a>
        </header>
        <main style="padding: 24px; max-width: 1400px; margin: 0 auto;">
          <div style="margin-bottom: 16px;">
            <form phx-change="search" phx-submit="search" style="display: flex; gap: 8px;">
              <input
                type="text"
                name="search"
                value={@search}
                placeholder="Search by name or ID..."
                phx-debounce="300"
                style="flex: 1; padding: 8px 14px; border: 1px solid #d1d5db; border-radius: 8px; font-size: 14px; outline: none;"
              />
            </form>
          </div>

          <Components.stats_bar
            counts={@status_counts}
            active={if @status_filter, do: String.to_existing_atom(@status_filter)}
          />

          <div :if={@executions == []}>
            <Components.empty_state message="No workflows found" />
          </div>

          <div :if={@executions != []}>
            <Components.execution_table executions={@executions} base_path={@base_path} />
            <Components.pagination page={@page} total_pages={@total_pages} />
          </div>
        </main>
      </div>
      """
    end

    defp load_data(socket) do
      %{
        page: page,
        per_page: per_page,
        status_filter: status,
        search: search
      } = socket.assigns

      {executions, total} =
        Queries.list_executions(
          status: status,
          search: if(search != "", do: search),
          page: page,
          per_page: per_page
        )

      status_counts = Queries.count_by_status()

      socket
      |> assign(:executions, executions)
      |> assign(:total, total)
      |> assign(:status_counts, status_counts)
    end

    defp schedule_refresh(interval) do
      Process.send_after(self(), :refresh, interval)
    end

    defp build_path(base, page, status, search) do
      params =
        %{}
        |> then(fn p -> if page > 1, do: Map.put(p, "page", page), else: p end)
        |> then(fn p -> if status, do: Map.put(p, "status", status), else: p end)
        |> then(fn p ->
          if search != "" and search != nil, do: Map.put(p, "search", search), else: p
        end)

      case URI.encode_query(params) do
        "" -> base
        qs -> "#{base}?#{qs}"
      end
    end

    defp parse_int(nil, default), do: default

    defp parse_int(val, default) when is_binary(val) do
      case Integer.parse(val) do
        {n, _} -> n
        :error -> default
      end
    end

    defp parse_int(val, _default) when is_integer(val), do: val
  end
end
