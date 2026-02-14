defmodule Floe.TestMigration do
  use Ecto.Migration

  def up do
    Floe.Migration.up()
  end

  def down do
    Floe.Migration.down()
  end
end
