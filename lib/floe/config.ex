defmodule Floe.Config do
  @moduledoc false

  def repo do
    Application.fetch_env!(:floe, :repo)
  end

  def oban_name do
    Application.get_env(:floe, :oban_name, Oban)
  end
end
