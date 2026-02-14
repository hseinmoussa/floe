defmodule Floe.Test.Steps.StepA do
  @behaviour Floe.Step

  @impl true
  def execute(input, _context) do
    {:ok, %{step_a_result: "processed", original: input["order_id"] || input[:order_id]}}
  end
end

defmodule Floe.Test.Steps.StepB do
  @behaviour Floe.Step

  @impl true
  def execute(input, _context) do
    {:ok, %{step_b_result: "charged", amount: input["amount"] || input[:amount] || 100}}
  end

  @impl true
  def compensate(_input, _context) do
    send(self(), {:compensated, :step_b})
    :ok
  end
end

defmodule Floe.Test.Steps.StepC do
  @behaviour Floe.Step

  @impl true
  def execute(_input, _context) do
    {:ok, %{step_c_result: "notified"}}
  end
end

defmodule Floe.Test.Steps.FailingStep do
  @behaviour Floe.Step

  @impl true
  def execute(_input, _context) do
    {:error, "something went wrong"}
  end
end

defmodule Floe.Test.Steps.CompensatingStepA do
  @behaviour Floe.Step

  @impl true
  def execute(input, _context) do
    {:ok, %{comp_a: "done", order: input["order_id"] || input[:order_id]}}
  end

  @impl true
  def compensate(_input, _context) do
    send(self(), {:compensated, :comp_step_a})
    :ok
  end
end

defmodule Floe.Test.Steps.CompensatingStepB do
  @behaviour Floe.Step

  @impl true
  def execute(input, _context) do
    {:ok, %{comp_b: "done", from_a: input[:comp_a] || input["comp_a"]}}
  end

  @impl true
  def compensate(_input, _context) do
    send(self(), {:compensated, :comp_step_b})
    :ok
  end
end

# Workflows

defmodule Floe.Test.SimpleWorkflow do
  use Floe.Workflow

  step(:step_a, Floe.Test.Steps.StepA)
  step(:step_b, Floe.Test.Steps.StepB)
  step(:step_c, Floe.Test.Steps.StepC)
end

defmodule Floe.Test.FailingWorkflow do
  use Floe.Workflow

  step(:step_a, Floe.Test.Steps.CompensatingStepA)
  step(:step_b, Floe.Test.Steps.CompensatingStepB)
  step(:failing, Floe.Test.Steps.FailingStep, retry: [max_attempts: 1])
end

defmodule Floe.Test.RetryWorkflow do
  use Floe.Workflow

  step(:failing, Floe.Test.Steps.FailingStep, retry: [max_attempts: 3])
end
