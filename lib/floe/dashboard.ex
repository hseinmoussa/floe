if Code.ensure_loaded?(Phoenix.LiveView) do
  defmodule Floe.Dashboard do
    @moduledoc """
    LiveView dashboard for Floe workflow orchestration.

    Mount the dashboard in your router with zero configuration:

        import Floe.Dashboard

        scope "/admin" do
          pipe_through [:browser]
          floe_dashboard "/floe"
        end

    ## Options

      * `:resolver` - a module implementing `Floe.Dashboard.Resolver` callbacks
        for authorization, data formatting, and custom columns. Default: `nil`

      * `:components_module` - a module providing the dashboard's function
        components. Must export the same functions as `Floe.Dashboard.Components`.
        Default: `Floe.Dashboard.Components`

      * `:layout_module` - a module providing the root layout component.
        Must export `render/1`. Default: `Floe.Dashboard.Layout`

      * `:per_page` - number of executions per page. Default: `20`

      * `:refresh_interval` - auto-refresh interval in milliseconds.
        Default: `2000`

    ## Custom resolver example

        defmodule MyApp.FloeResolver do
          @behaviour Floe.Dashboard.Resolver

          @impl true
          def authorize(conn), do: MyApp.Auth.admin?(conn)

          @impl true
          def format_input(input), do: Map.delete(input, "password")
        end

        floe_dashboard "/floe", resolver: MyApp.FloeResolver

    ## Using components independently

        import Floe.Dashboard.Components

        ~H\"\"\"
        <.status_badge status={@execution.status} />
        <.step_timeline steps={@steps} />
        <.json_viewer data={@execution.output} />
        \"\"\"
    """

    @doc """
    Mounts the Floe Dashboard routes at the given path.

    This macro generates a `live_session` with routes for the
    workflows index and workflow detail pages.
    """
    defmacro floe_dashboard(path, opts \\ []) do
      quote bind_quoted: [path: path, opts: opts] do
        resolver = Keyword.get(opts, :resolver)
        components_module = Keyword.get(opts, :components_module, Floe.Dashboard.Components)
        layout_module = Keyword.get(opts, :layout_module, Floe.Dashboard.Layout)
        per_page = Keyword.get(opts, :per_page, 20)
        refresh_interval = Keyword.get(opts, :refresh_interval, 2000)

        # Store module names as strings for cookie serialization
        session_opts = %{
          "resolver" => if(resolver, do: Atom.to_string(resolver)),
          "components_module" => Atom.to_string(components_module),
          "layout_module" => Atom.to_string(layout_module),
          "per_page" => per_page,
          "refresh_interval" => refresh_interval,
          "base_path" => path
        }

        live_session :floe_dashboard,
          on_mount: Floe.Dashboard.Hooks,
          session: session_opts do
          live(path, Floe.Dashboard.WorkflowsLive, :index)
          live("#{path}/:id", Floe.Dashboard.WorkflowLive, :show)
        end
      end
    end
  end
end
