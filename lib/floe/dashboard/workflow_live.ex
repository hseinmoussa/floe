if Code.ensure_loaded?(Phoenix.LiveView) do
  defmodule Floe.Dashboard.WorkflowLive do
    @moduledoc """
    LiveView for the workflow detail page.

    Shows a single execution with its step timeline, JSON data,
    and actions (cancel, signal).
    """

    use Phoenix.LiveView

    alias Floe.Dashboard.Queries
    alias Floe.Dashboard.Resolver
    alias Floe.Dashboard.Components

    @impl true
    def mount(_params, _session, socket) do
      {:ok,
       socket
       |> assign(:execution, nil)
       |> assign(:expanded_steps, %{})
       |> assign(:show_signal_modal, false)
       |> assign(:signal_name, "")
       |> assign(:signal_data, "{}")}
    end

    @impl true
    def handle_params(%{"id" => id}, _uri, socket) do
      case Queries.get_execution(id) do
        {:ok, execution} ->
          if connected?(socket) do
            schedule_refresh(socket.assigns.refresh_interval)
          end

          {:noreply, assign(socket, :execution, execution)}

        {:error, :not_found} ->
          {:noreply,
           socket
           |> put_flash(:error, "Workflow not found")
           |> push_navigate(to: socket.assigns.base_path)}
      end
    end

    @impl true
    def handle_event("toggle_step", %{"id" => step_id}, socket) do
      expanded = socket.assigns.expanded_steps
      updated = Map.update(expanded, step_id, true, &(!&1))
      {:noreply, assign(socket, :expanded_steps, updated)}
    end

    def handle_event("cancel_workflow", _params, socket) do
      case Floe.cancel(socket.assigns.execution.id) do
        {:ok, execution} ->
          {:noreply,
           socket
           |> assign(:execution, execution)
           |> put_flash(:info, "Workflow cancelled")}

        {:error, reason} ->
          {:noreply, put_flash(socket, :error, "Cancel failed: #{inspect(reason)}")}
      end
    end

    def handle_event("open_signal_modal", _params, socket) do
      waiting_step =
        Enum.find(socket.assigns.execution.steps, &(&1.status == :waiting))

      signal_name = if waiting_step, do: waiting_step.name, else: ""

      {:noreply,
       socket
       |> assign(:show_signal_modal, true)
       |> assign(:signal_name, signal_name)}
    end

    def handle_event("close_signal_modal", _params, socket) do
      {:noreply, assign(socket, :show_signal_modal, false)}
    end

    def handle_event("send_signal", %{"signal_name" => name, "signal_data" => data}, socket) do
      case Jason.decode(data) do
        {:ok, parsed_data} ->
          case Floe.signal(socket.assigns.execution.id, String.to_atom(name), parsed_data) do
            {:ok, execution} ->
              {:noreply,
               socket
               |> assign(:execution, execution)
               |> assign(:show_signal_modal, false)
               |> put_flash(:info, "Signal sent: #{name}")}

            {:error, reason} ->
              {:noreply, put_flash(socket, :error, "Signal failed: #{inspect(reason)}")}
          end

        {:error, _} ->
          {:noreply, put_flash(socket, :error, "Invalid JSON data")}
      end
    end

    def handle_event("back", _params, socket) do
      {:noreply, push_navigate(socket, to: socket.assigns.base_path)}
    end

    @impl true
    def handle_info(:refresh, socket) do
      case Queries.get_execution(socket.assigns.execution.id) do
        {:ok, execution} ->
          if execution.status in [:running, :pending, :waiting, :compensating] do
            schedule_refresh(socket.assigns.refresh_interval)
          end

          {:noreply, assign(socket, :execution, execution)}

        {:error, :not_found} ->
          {:noreply, socket}
      end
    end

    @impl true
    def render(assigns) do
      resolver = assigns.resolver

      assigns = assign(assigns, :resolver_mod, resolver)

      ~H"""
      <div style="font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; min-height: 100vh; background: #f9fafb; color: #111827;">
        <header style="background: white; border-bottom: 1px solid #e5e7eb; padding: 12px 24px;">
          <a href={@base_path} style="text-decoration: none; color: inherit;">
            <span style="font-size: 18px; font-weight: 700; letter-spacing: -0.5px;">Floe</span>
            <span style="font-size: 14px; color: #6b7280; margin-left: 6px;">Dashboard</span>
          </a>
        </header>
        <main style="padding: 24px; max-width: 1400px; margin: 0 auto;">
          <div :if={@execution == nil} style="text-align: center; padding: 48px; color: #9ca3af;">
            Loading...
          </div>

          <div :if={@execution != nil}>
            <button
              phx-click="back"
              style="background: none; border: none; color: #3b82f6; cursor: pointer; font-size: 14px; padding: 0; margin-bottom: 16px;"
            >
              &larr; Back to workflows
            </button>

            <div style="display: flex; justify-content: space-between; align-items: flex-start; margin-bottom: 24px; flex-wrap: wrap; gap: 12px;">
              <div>
                <h1 style="margin: 0 0 8px 0; font-size: 24px; font-weight: 700;">
                  {@execution.name}
                </h1>
                <div style="display: flex; gap: 12px; align-items: center; flex-wrap: wrap;">
                  <Components.status_badge status={@execution.status} />
                  <code style="font-size: 12px; color: #6b7280; background: #f3f4f6; padding: 2px 8px; border-radius: 4px;">
                    {@execution.id}
                  </code>
                </div>
              </div>
              <div style="display: flex; gap: 8px;">
                <button
                  :if={@execution.status in [:running, :waiting, :pending]}
                  phx-click="cancel_workflow"
                  data-confirm="Are you sure you want to cancel this workflow?"
                  style="padding: 8px 16px; border: 1px solid #ef4444; border-radius: 6px; background: white; color: #ef4444; cursor: pointer; font-size: 14px;"
                >
                  Cancel
                </button>
                <button
                  :if={@execution.status == :waiting}
                  phx-click="open_signal_modal"
                  style="padding: 8px 16px; border: none; border-radius: 6px; background: #3b82f6; color: white; cursor: pointer; font-size: 14px; font-weight: 500;"
                >
                  Send Signal
                </button>
              </div>
            </div>

            <div style="display: grid; grid-template-columns: repeat(auto-fit, minmax(200px, 1fr)); gap: 12px; margin-bottom: 24px;">
              <div style="background: white; border: 1px solid #e5e7eb; border-radius: 8px; padding: 12px;">
                <div style="font-size: 11px; color: #6b7280; font-weight: 600; margin-bottom: 4px;">Started</div>
                <div style="font-size: 14px;">
                  <Components.relative_time time={@execution.started_at || @execution.inserted_at} />
                </div>
              </div>
              <div style="background: white; border: 1px solid #e5e7eb; border-radius: 8px; padding: 12px;">
                <div style="font-size: 11px; color: #6b7280; font-weight: 600; margin-bottom: 4px;">Duration</div>
                <div style="font-size: 14px;">
                  <Components.duration from={@execution.started_at} to={@execution.completed_at} />
                </div>
              </div>
              <div style="background: white; border: 1px solid #e5e7eb; border-radius: 8px; padding: 12px;">
                <div style="font-size: 11px; color: #6b7280; font-weight: 600; margin-bottom: 4px;">Steps</div>
                <div style="font-size: 14px;">
                  <Components.step_progress steps={@execution.steps} />
                </div>
              </div>
            </div>

            <div style="display: grid; grid-template-columns: repeat(auto-fit, minmax(300px, 1fr)); gap: 16px; margin-bottom: 24px;">
              <div :if={@execution.input}>
                <h3 style="font-size: 14px; font-weight: 600; margin: 0 0 8px 0;">Input</h3>
                <Components.json_viewer data={Resolver.call(@resolver_mod, :format_input, [@execution.input], @execution.input)} />
              </div>
              <div :if={@execution.output}>
                <h3 style="font-size: 14px; font-weight: 600; margin: 0 0 8px 0;">Output</h3>
                <Components.json_viewer data={Resolver.call(@resolver_mod, :format_output, [@execution.output], @execution.output)} />
              </div>
              <div :if={@execution.error}>
                <h3 style="font-size: 14px; font-weight: 600; margin: 0 0 8px 0; color: #ef4444;">Error</h3>
                <Components.json_viewer data={Resolver.call(@resolver_mod, :format_error, [@execution.error], @execution.error)} />
              </div>
            </div>

            <h2 style="font-size: 18px; font-weight: 600; margin: 0 0 16px 0;">Steps</h2>
            <Components.step_timeline
              steps={@execution.steps}
              resolver={@resolver_mod}
              expanded={@expanded_steps}
            />

            <Components.signal_modal
              show={@show_signal_modal}
              signal_name={@signal_name}
              signal_data={@signal_data}
            />
          </div>
        </main>
      </div>
      """
    end

    defp schedule_refresh(interval) do
      Process.send_after(self(), :refresh, interval)
    end
  end
end
