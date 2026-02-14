defmodule Floe do
  @moduledoc """
  Durable workflow orchestration for Elixir, built on Oban.

  Floe lets you define multi-step workflows with parallel execution,
  conditional branching, external signals, compensation (saga pattern),
  automatic retries, and timeouts.

  ## Quick start

      defmodule MyApp.OrderWorkflow do
        use Floe.Workflow

        step :validate, MyApp.Steps.ValidateOrder

        parallel do
          step :charge, MyApp.Steps.ChargePayment
          step :reserve, MyApp.Steps.ReserveInventory
        end

        step :notify, MyApp.Steps.SendConfirmation
      end

      {:ok, execution} = Floe.start(MyApp.OrderWorkflow, %{order_id: 123})
      {:ok, execution} = Floe.get(execution.id)

  ## Delayed start

      {:ok, execution} = Floe.start(MyApp.OrderWorkflow, %{order_id: 123}, delay: 30)

  ## External signals

      {:ok, execution} = Floe.signal(workflow_id, :approval, %{approved_by: "admin"})
  """

  alias Floe.Engine

  @doc """
  Starts a new workflow execution.

  ## Options

    * `:delay` - Delay in seconds before the first step runs
    * `:scheduled_at` - `DateTime` when the first step should run

  Returns `{:ok, %Floe.Execution{}}` with the created execution record.
  """
  def start(workflow_module, input, opts \\ []) do
    Engine.start(workflow_module, input, opts)
  end

  @doc """
  Gets a workflow execution by ID, including all step records.

  Returns `{:ok, %Floe.Execution{}}` or `{:error, :not_found}`.
  """
  defdelegate get(workflow_id), to: Engine

  @doc """
  Cancels a running or waiting workflow.

  Returns `{:ok, %Floe.Execution{}}` or `{:error, reason}`.
  """
  defdelegate cancel(workflow_id), to: Engine

  @doc """
  Delivers an external signal to a waiting workflow.

  Finds the step waiting for the given signal name, marks it as completed
  with the provided data, and advances the workflow.

  Returns `{:ok, %Floe.Execution{}}` or `{:error, :signal_not_found}`.
  """
  def signal(workflow_id, signal_name, data \\ %{}) do
    Engine.signal(workflow_id, signal_name, data)
  end
end
