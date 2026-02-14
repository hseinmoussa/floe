if Code.ensure_loaded?(Phoenix.LiveView) do
  defmodule Floe.Dashboard.Layout do
    @moduledoc """
    Default root layout for the Floe Dashboard.

    Provides a clean layout with named slots for customization.
    Replace entirely by passing `layout_module: MyApp.FloeLayout`
    to the `floe_dashboard` router macro.

    ## Slots

      * `:header` - override the header section
      * `:sidebar` - add a sidebar
      * `:footer` - override the footer section
    """

    use Phoenix.Component

    slot(:header)
    slot(:sidebar)
    slot(:footer)
    slot(:inner_block, required: true)

    attr(:base_path, :string, default: "/floe")

    def render(assigns) do
      ~H"""
      <div style="font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; min-height: 100vh; background: #f9fafb; color: #111827;">
        <header style="background: white; border-bottom: 1px solid #e5e7eb; padding: 12px 24px; display: flex; align-items: center; justify-content: space-between;">
          {render_slot(@header) ||
            default_header(assigns)}
        </header>
        <div style="display: flex; min-height: calc(100vh - 57px);">
          <aside :if={@sidebar != []} style="width: 240px; background: white; border-right: 1px solid #e5e7eb; padding: 16px;">
            {render_slot(@sidebar)}
          </aside>
          <main style="flex: 1; padding: 24px; max-width: 1400px; margin: 0 auto; width: 100%;">
            {render_slot(@inner_block)}
          </main>
        </div>
        <footer :if={@footer != []} style="border-top: 1px solid #e5e7eb; padding: 12px 24px; text-align: center; color: #9ca3af; font-size: 12px;">
          {render_slot(@footer)}
        </footer>
      </div>
      """
    end

    defp default_header(assigns) do
      ~H"""
      <div style="display: flex; align-items: center; gap: 12px;">
        <a href={@base_path} style="text-decoration: none; color: inherit;">
          <span style="font-size: 18px; font-weight: 700; letter-spacing: -0.5px;">
            Floe
          </span>
          <span style="font-size: 14px; color: #6b7280; margin-left: 6px;">
            Dashboard
          </span>
        </a>
      </div>
      """
    end
  end
end
