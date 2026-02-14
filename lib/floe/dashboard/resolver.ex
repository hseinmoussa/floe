if Code.ensure_loaded?(Phoenix.LiveView) do
  defmodule Floe.Dashboard.Resolver do
    @moduledoc """
    Behaviour for customizing the Floe Dashboard.

    Implement this behaviour to control authorization, format data before display,
    and add custom columns to the executions table.

    All callbacks are optional — sensible defaults are used when not implemented.

    ## Example

        defmodule MyApp.FloeResolver do
          @behaviour Floe.Dashboard.Resolver

          @impl true
          def authorize(conn) do
            MyApp.Auth.admin?(conn)
          end

          @impl true
          def format_input(input) do
            Map.delete(input, "password")
          end

          @impl true
          def extra_columns do
            [:owner, :priority]
          end

          @impl true
          def render_extra_column(:owner, execution) do
            get_in(execution.input, ["owner"]) || "—"
          end

          def render_extra_column(:priority, execution) do
            get_in(execution.input, ["priority"]) || "normal"
          end
        end

    Then pass it to the router macro:

        floe_dashboard "/floe", resolver: MyApp.FloeResolver
    """

    @doc """
    Authorize access to the dashboard.

    Receives the `Plug.Conn` and should return `true` to allow access
    or `false` to deny. Defaults to `true` (open access).
    """
    @callback authorize(conn :: Plug.Conn.t()) :: boolean()

    @doc """
    Format workflow input before display.

    Use this to redact sensitive fields. Receives the raw input map
    and should return the formatted map. Defaults to identity (no changes).
    """
    @callback format_input(input :: map() | nil) :: map() | nil

    @doc """
    Format workflow output before display.

    Defaults to identity (no changes).
    """
    @callback format_output(output :: map() | nil) :: map() | nil

    @doc """
    Format workflow error before display.

    Defaults to identity (no changes).
    """
    @callback format_error(error :: map() | nil) :: map() | nil

    @doc """
    Return a list of extra column identifiers for the executions table.

    Each identifier will be passed to `render_extra_column/2` for rendering.
    Defaults to `[]` (no extra columns).
    """
    @callback extra_columns() :: [atom()]

    @doc """
    Render the value for a custom column.

    Receives the column identifier and the execution struct.
    Should return a string or safe HTML content.
    """
    @callback render_extra_column(column :: atom(), execution :: Floe.Execution.t()) :: String.t()

    @optional_callbacks [
      authorize: 1,
      format_input: 1,
      format_output: 1,
      format_error: 1,
      extra_columns: 0,
      render_extra_column: 2
    ]

    @doc """
    Calls the resolver callback if implemented, otherwise returns the default.
    """
    def call(nil, _callback, _args, default), do: default

    def call(resolver, callback, args, default) do
      if function_exported?(resolver, callback, length(args)) do
        apply(resolver, callback, args)
      else
        default
      end
    end
  end
end
