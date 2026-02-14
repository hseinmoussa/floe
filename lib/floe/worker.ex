defmodule Floe.Worker do
  @moduledoc """
  Oban worker that executes individual workflow steps.

  Each step in a Floe workflow runs as an Oban job. This provides durability
  (steps survive process crashes), observability (via Oban's telemetry), and
  configurable concurrency.
  """

  use Oban.Worker,
    queue: :floe_workflows,
    max_attempts: 1

  import Ecto.Query
  alias Floe.{Config, Engine, Execution, StepRecord}

  @impl Oban.Worker
  def perform(%Oban.Job{args: args}) do
    %{
      "workflow_id" => workflow_id,
      "workflow_module" => workflow_module_str,
      "step_name" => step_name_str
    } = args

    workflow_module =
      workflow_module_str
      |> String.replace_leading("Elixir.", "")
      |> then(&("Elixir." <> &1))
      |> String.to_existing_atom()

    step_name = String.to_existing_atom(step_name_str)
    step_def = workflow_module.__floe_step__(step_name)

    repo = Config.repo()

    # Check execution status — skip if cancelled or terminal
    execution = repo.get!(Execution, workflow_id)

    if execution.status in [:cancelled, :completed, :failed, :compensated] do
      :ok
    else
      # Transition delayed workflows from pending to running
      if execution.status == :pending do
        execution
        |> Execution.status_changeset(:running, %{started_at: DateTime.utc_now()})
        |> repo.update!()
      end

      # Mark step as running
      step_record =
        repo.one!(
          from(s in StepRecord,
            where: s.workflow_id == ^workflow_id,
            where: s.name == ^step_name_str
          )
        )

      step_record
      |> StepRecord.status_changeset(:running, %{started_at: DateTime.utc_now()})
      |> repo.update!()

      # Build input and context
      input = Engine.build_step_input(workflow_id)
      context = Engine.build_context(workflow_id, step_name)

      # Execute the step with optional timeout
      result =
        if step_def.timeout do
          task = Task.async(fn -> step_def.module.execute(input, context) end)

          case Task.yield(task, step_def.timeout) || Task.shutdown(task) do
            {:ok, result} -> result
            nil -> {:error, :timeout}
          end
        else
          step_def.module.execute(input, context)
        end

      case result do
        {:ok, output} when is_map(output) ->
          Engine.advance(workflow_id, workflow_module, step_name, output)
          :ok

        {:error, reason} ->
          Engine.fail(workflow_id, workflow_module, step_name, reason)
          :ok
      end
    end
  end
end
