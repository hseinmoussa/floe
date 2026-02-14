defmodule Floe.Migration do
  @moduledoc """
  Creates the database tables used by Floe.

  ## Usage

  Generate a migration:

      mix ecto.gen.migration add_floe_tables

  Then call `Floe.Migration` in the migration:

      defmodule MyApp.Repo.Migrations.AddFloeTables do
        use Ecto.Migration

        def up, do: Floe.Migration.up()
        def down, do: Floe.Migration.down()
      end
  """

  use Ecto.Migration

  def up do
    create table(:floe_workflows, primary_key: false) do
      add(:id, :binary_id, primary_key: true)
      add(:name, :string, null: false)
      add(:status, :string, null: false, default: "pending")
      add(:input, :map)
      add(:output, :map)
      add(:error, :map)
      add(:started_at, :utc_datetime_usec)
      add(:completed_at, :utc_datetime_usec)

      timestamps(type: :utc_datetime_usec)
    end

    create(index(:floe_workflows, [:status]))
    create(index(:floe_workflows, [:name]))
    create(index(:floe_workflows, [:inserted_at]))

    create table(:floe_steps, primary_key: false) do
      add(:id, :binary_id, primary_key: true)

      add(
        :workflow_id,
        references(:floe_workflows, type: :binary_id, on_delete: :delete_all),
        null: false
      )

      add(:name, :string, null: false)
      add(:position, :integer, null: false)
      add(:group, :integer)
      add(:type, :string, null: false, default: "step")
      add(:status, :string, null: false, default: "pending")
      add(:input, :map)
      add(:output, :map)
      add(:error, :map)
      add(:attempts, :integer, default: 0)
      add(:started_at, :utc_datetime_usec)
      add(:completed_at, :utc_datetime_usec)

      timestamps(type: :utc_datetime_usec)
    end

    create(index(:floe_steps, [:workflow_id]))
    create(index(:floe_steps, [:workflow_id, :position]))
    create(index(:floe_steps, [:workflow_id, :group]))
    create(index(:floe_steps, [:status]))
  end

  def down do
    drop_if_exists(table(:floe_steps))
    drop_if_exists(table(:floe_workflows))
  end
end
