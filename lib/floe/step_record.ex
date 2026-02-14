defmodule Floe.StepRecord do
  @moduledoc """
  Ecto schema representing a single step execution within a workflow.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @timestamps_opts [type: :utc_datetime_usec]

  @statuses [
    :pending,
    :running,
    :completed,
    :failed,
    :compensating,
    :compensated,
    :skipped,
    :waiting
  ]

  schema "floe_steps" do
    field(:name, :string)
    field(:position, :integer)
    field(:group, :integer)
    field(:type, :string, default: "step")
    field(:status, Ecto.Enum, values: @statuses)
    field(:input, :map)
    field(:output, :map)
    field(:error, :map)
    field(:attempts, :integer, default: 0)
    field(:started_at, :utc_datetime_usec)
    field(:completed_at, :utc_datetime_usec)

    belongs_to(:workflow, Floe.Execution, type: :binary_id)

    timestamps()
  end

  @doc false
  def create_changeset(attrs) do
    %__MODULE__{}
    |> cast(attrs, [:name, :position, :group, :type, :workflow_id, :input])
    |> validate_required([:name, :position, :workflow_id])
    |> put_change(:status, :pending)
    |> put_change(:attempts, 0)
  end

  @doc false
  def status_changeset(step, status, attrs \\ %{}) do
    step
    |> cast(attrs, [:output, :error, :attempts, :started_at, :completed_at])
    |> put_change(:status, status)
  end
end
