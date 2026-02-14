if Code.ensure_loaded?(Phoenix.LiveView) do
  defmodule Floe.Dashboard.Components do
    @moduledoc """
    Importable function components for the Floe Dashboard.

    Every component can be used independently in your own LiveViews.

    ## Example

        import Floe.Dashboard.Components

        def render(assigns) do
          ~H\"\"\"
          <.status_badge status={@execution.status} />
          <.step_timeline steps={@steps} />
          <.json_viewer data={@execution.output} />
          \"\"\"
        end

    All components accept a `:class` attribute for CSS customization.
    """

    use Phoenix.Component

    @default_colors %{
      pending: "background-color: #6b7280; color: white;",
      running: "background-color: #3b82f6; color: white;",
      completed: "background-color: #10b981; color: white;",
      failed: "background-color: #ef4444; color: white;",
      compensating: "background-color: #f59e0b; color: white;",
      compensated: "background-color: #8b5cf6; color: white;",
      cancelled: "background-color: #6b7280; color: white;",
      waiting: "background-color: #f59e0b; color: white;",
      skipped: "background-color: #9ca3af; color: white;"
    }

    # ── Status Badge ──────────────────────────────────────────────────

    @doc """
    Renders a colored status badge.

    ## Attributes

      * `:status` - atom or string status (required)
      * `:class` - additional CSS classes
      * `:colors` - custom color map `%{status_atom => css_style_string}`
    """
    attr(:status, :any, required: true)
    attr(:class, :string, default: "")
    attr(:colors, :map, default: %{})

    def status_badge(assigns) do
      status = to_atom(assigns.status)
      colors = Map.merge(@default_colors, assigns.colors)
      style = Map.get(colors, status, "background-color: #6b7280; color: white;")

      assigns = assign(assigns, status: status, badge_style: style)

      ~H"""
      <span
        style={"display: inline-block; padding: 2px 8px; border-radius: 9999px; font-size: 12px; font-weight: 600; #{@badge_style}"}
        class={@class}
      >
        {@status}
      </span>
      """
    end

    # ── Execution Table ───────────────────────────────────────────────

    @doc """
    Renders a table of workflow executions.

    ## Attributes

      * `:executions` - list of `Floe.Execution` structs (required)
      * `:base_path` - base path for links (required)
      * `:class` - additional CSS classes

    ## Slots

      * `:col` - custom columns. Receives the execution via `:let`. Accepts `label` attribute.
      * `:action` - custom row actions. Receives the execution via `:let`.
    """
    attr(:executions, :list, required: true)
    attr(:base_path, :string, required: true)
    attr(:class, :string, default: "")

    slot :col do
      attr(:label, :string)
    end

    slot(:action)

    def execution_table(assigns) do
      ~H"""
      <div style="overflow-x: auto;" class={@class}>
        <table style="width: 100%; border-collapse: collapse; font-size: 14px;">
          <thead>
            <tr style="border-bottom: 2px solid #e5e7eb; text-align: left;">
              <th style="padding: 12px 8px; font-weight: 600;">ID</th>
              <th style="padding: 12px 8px; font-weight: 600;">Name</th>
              <th style="padding: 12px 8px; font-weight: 600;">Status</th>
              <th style="padding: 12px 8px; font-weight: 600;">Steps</th>
              <th style="padding: 12px 8px; font-weight: 600;">Started</th>
              <th style="padding: 12px 8px; font-weight: 600;">Duration</th>
              <th :for={col <- @col} style="padding: 12px 8px; font-weight: 600;">
                {col[:label]}
              </th>
              <th :if={@action != []} style="padding: 12px 8px; font-weight: 600;">Actions</th>
            </tr>
          </thead>
          <tbody>
            <tr
              :for={exec <- @executions}
              style="border-bottom: 1px solid #f3f4f6; cursor: pointer;"
              phx-click="navigate"
              phx-value-path={"#{@base_path}/#{exec.id}"}
            >
              <td style="padding: 10px 8px;">
                <.truncated_id id={exec.id} />
              </td>
              <td style="padding: 10px 8px; font-weight: 500;">{exec.name}</td>
              <td style="padding: 10px 8px;">
                <.status_badge status={exec.status} />
              </td>
              <td style="padding: 10px 8px;">
                <.step_progress steps={exec.steps} />
              </td>
              <td style="padding: 10px 8px;">
                <.relative_time time={exec.started_at || exec.inserted_at} />
              </td>
              <td style="padding: 10px 8px;">
                <.duration from={exec.started_at} to={exec.completed_at} />
              </td>
              <td :for={col <- @col} style="padding: 10px 8px;">
                {render_slot(col, exec)}
              </td>
              <td :if={@action != []} style="padding: 10px 8px;">
                {render_slot(@action, exec)}
              </td>
            </tr>
          </tbody>
        </table>
      </div>
      """
    end

    # ── Step Progress (mini) ──────────────────────────────────────────

    @doc """
    Renders a compact step progress indicator (e.g., "3/5").
    """
    attr(:steps, :list, required: true)
    attr(:class, :string, default: "")

    def step_progress(assigns) do
      completed =
        Enum.count(assigns.steps, fn s ->
          s.status in [:completed, :skipped]
        end)

      total = length(assigns.steps)
      assigns = assign(assigns, completed: completed, total: total)

      ~H"""
      <span class={@class} style="font-size: 13px; color: #6b7280;">
        {@completed}/{@total}
      </span>
      """
    end

    # ── Step Timeline ─────────────────────────────────────────────────

    @doc """
    Renders the step timeline grouped by execution group.

    Parallel steps (same group) are shown side-by-side.

    ## Attributes

      * `:steps` - list of `Floe.StepRecord` structs (required)
      * `:resolver` - optional resolver module for formatting
      * `:class` - additional CSS classes

    ## Slots

      * `:step_extra` - extra content per step. Receives the step via `:let`.
    """
    attr(:steps, :list, required: true)
    attr(:resolver, :any, default: nil)
    attr(:class, :string, default: "")
    attr(:expanded, :map, default: %{})

    slot(:step_extra)

    def step_timeline(assigns) do
      groups =
        assigns.steps
        |> Enum.group_by(& &1.group)
        |> Enum.sort_by(&elem(&1, 0))

      assigns = assign(assigns, groups: groups)

      ~H"""
      <div class={@class} style="display: flex; flex-direction: column; gap: 4px;">
        <div :for={{group_num, group_steps} <- @groups}>
          <div style="font-size: 11px; color: #9ca3af; margin-bottom: 4px; padding-left: 4px;">
            Group {group_num}
            <span :if={length(group_steps) > 1} style="margin-left: 4px; font-style: italic;">
              (parallel)
            </span>
          </div>
          <div style={"display: #{if length(group_steps) > 1, do: "flex", else: "block"}; gap: 8px; flex-wrap: wrap;"}>
            <div
              :for={step <- group_steps}
              style="flex: 1; min-width: 200px; border: 1px solid #e5e7eb; border-radius: 8px; padding: 12px; margin-bottom: 8px; background: white;"
            >
              <div style="display: flex; justify-content: space-between; align-items: center; margin-bottom: 8px;">
                <span style="font-weight: 600; font-size: 14px;">{step.name}</span>
                <.status_badge status={step.status} />
              </div>
              <div style="font-size: 12px; color: #6b7280; display: flex; gap: 12px; flex-wrap: wrap;">
                <span>Type: {step.type}</span>
                <span>Attempts: {step.attempts}</span>
                <span>
                  <.duration from={step.started_at} to={step.completed_at} />
                </span>
              </div>
              <div
                :if={Map.get(@expanded, step.id)}
                style="margin-top: 8px; border-top: 1px solid #f3f4f6; padding-top: 8px;"
              >
                <div :if={step.input} style="margin-bottom: 8px;">
                  <div style="font-size: 11px; font-weight: 600; color: #6b7280; margin-bottom: 4px;">
                    Input
                  </div>
                  <.json_viewer
                    data={format_data(@resolver, :format_input, step.input)}
                    max_height="150px"
                  />
                </div>
                <div :if={step.output} style="margin-bottom: 8px;">
                  <div style="font-size: 11px; font-weight: 600; color: #6b7280; margin-bottom: 4px;">
                    Output
                  </div>
                  <.json_viewer
                    data={format_data(@resolver, :format_output, step.output)}
                    max_height="150px"
                  />
                </div>
                <div :if={step.error}>
                  <div style="font-size: 11px; font-weight: 600; color: #ef4444; margin-bottom: 4px;">
                    Error
                  </div>
                  <.json_viewer
                    data={format_data(@resolver, :format_error, step.error)}
                    max_height="150px"
                  />
                </div>
              </div>
              {render_slot(@step_extra, step)}
            </div>
          </div>
        </div>
      </div>
      """
    end

    # ── JSON Viewer ───────────────────────────────────────────────────

    @doc """
    Renders a formatted JSON viewer.

    ## Attributes

      * `:data` - map or nil to display (required)
      * `:class` - additional CSS classes
      * `:max_height` - max height with scroll (default: "300px")
    """
    attr(:data, :any, required: true)
    attr(:class, :string, default: "")
    attr(:max_height, :string, default: "300px")

    def json_viewer(assigns) do
      formatted =
        case assigns.data do
          nil -> "null"
          data -> Jason.encode!(data, pretty: true)
        end

      assigns = assign(assigns, formatted: formatted)

      ~H"""
      <pre
        style={"background: #f9fafb; border: 1px solid #e5e7eb; border-radius: 6px; padding: 12px; font-size: 12px; font-family: monospace; overflow: auto; max-height: #{@max_height}; white-space: pre-wrap; word-break: break-all;"}
        class={@class}
      >{@formatted}</pre>
      """
    end

    # ── Pagination ────────────────────────────────────────────────────

    @doc """
    Renders pagination controls.

    ## Attributes

      * `:page` - current page number (required)
      * `:total_pages` - total number of pages (required)
      * `:class` - additional CSS classes
      * `:max_pages` - max page buttons to show (default: 7)
    """
    attr(:page, :integer, required: true)
    attr(:total_pages, :integer, required: true)
    attr(:class, :string, default: "")
    attr(:max_pages, :integer, default: 7)

    def pagination(assigns) do
      pages = page_range(assigns.page, assigns.total_pages, assigns.max_pages)
      assigns = assign(assigns, pages: pages)

      ~H"""
      <div
        :if={@total_pages > 1}
        style="display: flex; gap: 4px; align-items: center; justify-content: center; padding: 16px 0;"
        class={@class}
      >
        <button
          :if={@page > 1}
          phx-click="page"
          phx-value-page={@page - 1}
          style="padding: 6px 12px; border: 1px solid #e5e7eb; border-radius: 6px; background: white; cursor: pointer; font-size: 13px;"
        >
          Prev
        </button>
        <button
          :for={p <- @pages}
          phx-click="page"
          phx-value-page={p}
          style={"padding: 6px 12px; border: 1px solid #{if p == @page, do: "#3b82f6", else: "#e5e7eb"}; border-radius: 6px; background: #{if p == @page, do: "#3b82f6", else: "white"}; color: #{if p == @page, do: "white", else: "#374151"}; cursor: pointer; font-size: 13px; font-weight: #{if p == @page, do: "600", else: "400"};"}
        >
          {p}
        </button>
        <button
          :if={@page < @total_pages}
          phx-click="page"
          phx-value-page={@page + 1}
          style="padding: 6px 12px; border: 1px solid #e5e7eb; border-radius: 6px; background: white; cursor: pointer; font-size: 13px;"
        >
          Next
        </button>
      </div>
      """
    end

    # ── Stats Bar ─────────────────────────────────────────────────────

    @doc """
    Renders status filter tabs with counts.

    ## Attributes

      * `:counts` - map of `%{status => count}` (required)
      * `:active` - currently active filter (nil for "all")
      * `:class` - additional CSS classes
      * `:statuses` - list of statuses to show (default: all)
    """
    attr(:counts, :map, required: true)
    attr(:active, :any, default: nil)
    attr(:class, :string, default: "")

    attr(:statuses, :list,
      default: [
        :running,
        :pending,
        :completed,
        :failed,
        :waiting,
        :compensating,
        :compensated,
        :cancelled
      ]
    )

    def stats_bar(assigns) do
      total = assigns.counts |> Map.values() |> Enum.sum()
      assigns = assign(assigns, total: total)

      ~H"""
      <div
        style="display: flex; gap: 4px; flex-wrap: wrap; padding: 8px 0; border-bottom: 1px solid #e5e7eb; margin-bottom: 16px;"
        class={@class}
      >
        <button
          phx-click="filter"
          phx-value-status=""
          style={"padding: 6px 14px; border-radius: 6px; border: none; cursor: pointer; font-size: 13px; font-weight: #{if @active == nil, do: "600", else: "400"}; background: #{if @active == nil, do: "#e5e7eb", else: "transparent"}; color: #374151;"}
        >
          All ({@total})
        </button>
        <button
          :for={status <- @statuses}
          :if={Map.get(@counts, status, 0) > 0}
          phx-click="filter"
          phx-value-status={status}
          style={"padding: 6px 14px; border-radius: 6px; border: none; cursor: pointer; font-size: 13px; font-weight: #{if @active == status, do: "600", else: "400"}; background: #{if @active == status, do: "#e5e7eb", else: "transparent"}; color: #374151;"}
        >
          {status} ({Map.get(@counts, status, 0)})
        </button>
      </div>
      """
    end

    # ── Duration ──────────────────────────────────────────────────────

    @doc """
    Renders a human-readable duration between two timestamps.

    ## Attributes

      * `:from` - start datetime (required)
      * `:to` - end datetime (nil means ongoing)
      * `:class` - additional CSS classes
    """
    attr(:from, :any, required: true)
    attr(:to, :any, default: nil)
    attr(:class, :string, default: "")

    def duration(assigns) do
      text = format_duration(assigns.from, assigns.to)
      assigns = assign(assigns, text: text)

      ~H"""
      <span class={@class} style="font-size: 13px; color: #6b7280;">{@text}</span>
      """
    end

    # ── Truncated ID ──────────────────────────────────────────────────

    @doc """
    Renders a truncated UUID with full ID in the title tooltip.

    ## Attributes

      * `:id` - the full UUID string (required)
      * `:class` - additional CSS classes
    """
    attr(:id, :string, required: true)
    attr(:class, :string, default: "")

    def truncated_id(assigns) do
      short = String.slice(assigns.id, 0, 8)
      assigns = assign(assigns, short: short)

      ~H"""
      <code
        title={@id}
        style="font-size: 12px; color: #6b7280; background: #f3f4f6; padding: 2px 6px; border-radius: 4px; cursor: help;"
        class={@class}
      >{@short}</code>
      """
    end

    # ── Relative Time ─────────────────────────────────────────────────

    @doc """
    Renders a relative time display (e.g., "2 min ago").

    ## Attributes

      * `:time` - a DateTime or nil (required)
      * `:class` - additional CSS classes
    """
    attr(:time, :any, required: true)
    attr(:class, :string, default: "")

    def relative_time(assigns) do
      text = format_relative(assigns.time)
      assigns = assign(assigns, text: text)

      ~H"""
      <span class={@class} title={if @time, do: Calendar.strftime(@time, "%Y-%m-%d %H:%M:%S UTC")}>
        {@text}
      </span>
      """
    end

    # ── Empty State ───────────────────────────────────────────────────

    @doc """
    Renders a placeholder when no data is available.

    ## Attributes

      * `:message` - display message (default: "No workflows found")
      * `:class` - additional CSS classes

    ## Slots

      * `:inner_block` - custom content to replace the default message
    """
    attr(:message, :string, default: "No workflows found")
    attr(:class, :string, default: "")

    slot(:inner_block)

    def empty_state(assigns) do
      ~H"""
      <div
        style="text-align: center; padding: 48px 16px; color: #9ca3af; font-size: 15px;"
        class={@class}
      >
        {render_slot(@inner_block) || @message}
      </div>
      """
    end

    # ── Signal Modal ──────────────────────────────────────────────────

    @doc """
    Renders a modal for sending signals to a waiting workflow.

    ## Attributes

      * `:show` - whether the modal is visible (required)
      * `:signal_name` - pre-filled signal name
      * `:signal_data` - pre-filled signal data JSON string
      * `:class` - additional CSS classes

    ## Slots

      * `:extra_fields` - additional form fields to include
    """
    attr(:show, :boolean, required: true)
    attr(:signal_name, :string, default: "")
    attr(:signal_data, :string, default: "{}")
    attr(:class, :string, default: "")

    slot(:extra_fields)

    def signal_modal(assigns) do
      ~H"""
      <div
        :if={@show}
        style="position: fixed; inset: 0; background: rgba(0,0,0,0.5); display: flex; align-items: center; justify-content: center; z-index: 50;"
        phx-click="close_signal_modal"
        class={@class}
      >
        <div
          style="background: white; border-radius: 12px; padding: 24px; width: 100%; max-width: 480px; box-shadow: 0 20px 60px rgba(0,0,0,0.3);"
          phx-click-away="close_signal_modal"
        >
          <h3 style="margin: 0 0 16px 0; font-size: 18px; font-weight: 600;">Send Signal</h3>
          <form phx-submit="send_signal">
            <div style="margin-bottom: 12px;">
              <label style="display: block; font-size: 13px; font-weight: 500; margin-bottom: 4px;">
                Signal Name
              </label>
              <input
                type="text"
                name="signal_name"
                value={@signal_name}
                required
                style="width: 100%; padding: 8px 12px; border: 1px solid #d1d5db; border-radius: 6px; font-size: 14px; box-sizing: border-box;"
              />
            </div>
            <div style="margin-bottom: 16px;">
              <label style="display: block; font-size: 13px; font-weight: 500; margin-bottom: 4px;">
                Data (JSON)
              </label>
              <textarea
                name="signal_data"
                rows="4"
                style="width: 100%; padding: 8px 12px; border: 1px solid #d1d5db; border-radius: 6px; font-size: 13px; font-family: monospace; box-sizing: border-box;"
              >{@signal_data}</textarea>
            </div>
            {render_slot(@extra_fields)}
            <div style="display: flex; gap: 8px; justify-content: flex-end;">
              <button
                type="button"
                phx-click="close_signal_modal"
                style="padding: 8px 16px; border: 1px solid #d1d5db; border-radius: 6px; background: white; cursor: pointer; font-size: 14px;"
              >
                Cancel
              </button>
              <button
                type="submit"
                style="padding: 8px 16px; border: none; border-radius: 6px; background: #3b82f6; color: white; cursor: pointer; font-size: 14px; font-weight: 500;"
              >
                Send
              </button>
            </div>
          </form>
        </div>
      </div>
      """
    end

    # ── Helpers ────────────────────────────────────────────────────────

    @doc false
    def format_duration(nil, _to), do: "—"

    def format_duration(from, nil) do
      diff = DateTime.diff(DateTime.utc_now(), from, :millisecond)
      humanize_ms(diff) <> "..."
    end

    def format_duration(from, to) do
      diff = DateTime.diff(to, from, :millisecond)
      humanize_ms(diff)
    end

    @doc false
    def format_relative(nil), do: "—"

    def format_relative(time) do
      diff = DateTime.diff(DateTime.utc_now(), time, :second)

      cond do
        diff < 5 -> "just now"
        diff < 60 -> "#{diff}s ago"
        diff < 3600 -> "#{div(diff, 60)}m ago"
        diff < 86400 -> "#{div(diff, 3600)}h ago"
        true -> "#{div(diff, 86400)}d ago"
      end
    end

    defp humanize_ms(ms) when ms < 1000, do: "#{ms}ms"
    defp humanize_ms(ms) when ms < 60_000, do: "#{Float.round(ms / 1000, 1)}s"
    defp humanize_ms(ms) when ms < 3_600_000, do: "#{div(ms, 60_000)}m #{rem(div(ms, 1000), 60)}s"
    defp humanize_ms(ms), do: "#{div(ms, 3_600_000)}h #{rem(div(ms, 60_000), 60)}m"

    defp to_atom(status) when is_atom(status), do: status
    defp to_atom(status) when is_binary(status), do: String.to_existing_atom(status)

    defp format_data(nil, _callback, data), do: data

    defp format_data(resolver, callback, data) do
      Floe.Dashboard.Resolver.call(resolver, callback, [data], data)
    end

    defp page_range(current, total, max_pages) do
      half = div(max_pages, 2)
      start = max(1, current - half)
      finish = min(total, start + max_pages - 1)
      start = max(1, finish - max_pages + 1)
      Enum.to_list(start..finish)
    end
  end
end
