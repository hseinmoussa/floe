defmodule Floe.Execution do
  @moduledoc """
  Ecto schema representing a workflow execution.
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
    :cancelled,
    :waiting
  ]

  schema "floe_workflows" do
    field(:name, :string)
    field(:status, Ecto.Enum, values: @statuses)
    field(:input, :map)
    field(:output, :map)
    field(:error, :map)
    field(:started_at, :utc_datetime_usec)
    field(:completed_at, :utc_datetime_usec)

    has_many(:steps, Floe.StepRecord, foreign_key: :workflow_id)

    timestamps()
  end

  @doc false
  def create_changeset(attrs) do
    %__MODULE__{}
    |> cast(attrs, [:name, :input])
    |> validate_required([:name, :input])
    |> put_change(:status, :pending)
  end

  @doc false
  def status_changeset(execution, status, attrs \\ %{}) do
    execution
    |> cast(attrs, [:output, :error, :started_at, :completed_at])
    |> put_change(:status, status)
  end
end
