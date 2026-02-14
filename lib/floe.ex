defmodule Floe do
  @moduledoc """
  Durable workflow orchestration for Elixir, built on Oban.

  Floe lets you define multi-step workflows with compensation (saga pattern),
  automatic retries, and timeouts. Each step runs as an Oban job, giving you
  durability, observability, and fault tolerance out of the box.

  ## Quick start

      defmodule MyApp.OrderWorkflow do
        use Floe.Workflow

        step :validate, MyApp.Steps.ValidateOrder
        step :charge, MyApp.Steps.ChargePayment
        step :reserve, MyApp.Steps.ReserveInventory
        step :notify, MyApp.Steps.SendConfirmation
      end

      {:ok, execution} = Floe.start(MyApp.OrderWorkflow, %{order_id: 123})
      {:ok, execution} = Floe.get(execution.id)
  """

  alias Floe.Engine

  @doc """
  Starts a new workflow execution.

  Returns `{:ok, %Floe.Execution{}}` with the created execution record.
  The first step is automatically enqueued as an Oban job.
  """
  defdelegate start(workflow_module, input), to: Engine

  @doc """
  Gets a workflow execution by ID, including all step records.

  Returns `{:ok, %Floe.Execution{}}` or `{:error, :not_found}`.
  """
  defdelegate get(workflow_id), to: Engine

  @doc """
  Cancels a running workflow.

  Only workflows with status `:pending` or `:running` can be cancelled.
  Returns `{:ok, %Floe.Execution{}}` or `{:error, reason}`.
  """
  defdelegate cancel(workflow_id), to: Engine
end
