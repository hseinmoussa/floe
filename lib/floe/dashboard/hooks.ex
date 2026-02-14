if Code.ensure_loaded?(Phoenix.LiveView) do
  defmodule Floe.Dashboard.Hooks do
    @moduledoc """
    LiveView `on_mount` hook for the Floe Dashboard.

    Extracts configuration from the session and stores it in socket assigns.
    Used automatically by the `floe_dashboard` router macro.
    """

    import Phoenix.Component, only: [assign: 3]

    def on_mount(:default, _params, session, socket) do
      socket =
        socket
        |> assign(:resolver, to_module(session["resolver"]))
        |> assign(:components_module, to_module(session["components_module"]) || Floe.Dashboard.Components)
        |> assign(:layout_module, to_module(session["layout_module"]) || Floe.Dashboard.Layout)
        |> assign(:per_page, session["per_page"] || 20)
        |> assign(:refresh_interval, session["refresh_interval"] || 2000)
        |> assign(:base_path, session["base_path"] || "/floe")

      {:cont, socket}
    end

    defp to_module(nil), do: nil
    defp to_module(name) when is_binary(name), do: String.to_existing_atom(name)
    defp to_module(mod) when is_atom(mod), do: mod
  end
end
