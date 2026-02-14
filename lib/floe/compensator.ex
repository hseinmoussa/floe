defmodule Floe.Compensator do
  @moduledoc """
  Handles saga-pattern compensation for failed workflows.

  When a workflow step fails after exhausting retries, the compensator
  runs compensation functions for all previously completed steps in
  reverse order. Skipped and waiting steps are not compensated.
  """

  import Ecto.Query
  alias Floe.{Config, Execution, StepRecord}

  @doc """
  Runs compensation for a failed workflow.

  Iterates through completed steps in reverse order and calls their
  compensation functions. If all compensations succeed, the workflow
  status is set to `:compensated`. If any compensation fails, the
  workflow status remains `:failed` with the error recorded.
  """
  def compensate(workflow_id, workflow_module) do
    repo = Config.repo()

    execution =
      repo.get!(Execution, workflow_id)
      |> repo.preload(steps: from(s in StepRecord, order_by: [desc: s.position]))

    # Only compensate completed steps (not skipped, waiting, or pending)
    completed_steps =
      Enum.filter(execution.steps, &(&1.status == :completed))

    # Build results map from all completed steps
    results =
      Map.new(completed_steps, fn step ->
        {String.to_existing_atom(step.name), step.output || %{}}
      end)

    # Run compensations in reverse order (completed_steps already desc by position)
    compensation_results =
      Enum.map(completed_steps, fn step_record ->
        step_name = String.to_existing_atom(step_record.name)
        step_def = workflow_module.__floe_step__(step_name)

        if step_def == nil do
          :ok
        else
          # Mark step as compensating
          step_record
          |> StepRecord.status_changeset(:compensating)
          |> repo.update!()

          case run_compensation(step_def, step_record, results, workflow_id) do
            :ok ->
              step_record
              |> StepRecord.status_changeset(:compensated, %{completed_at: DateTime.utc_now()})
              |> repo.update!()

              :ok

            {:error, reason} ->
              step_record
              |> StepRecord.status_changeset(:compensating, %{
                error: %{"compensation_error" => inspect(reason)}
              })
              |> repo.update!()

              {:error, step_name, reason}
          end
        end
      end)

    failures = Enum.filter(compensation_results, &match?({:error, _, _}, &1))

    if failures == [] do
      execution
      |> Execution.status_changeset(:compensated, %{completed_at: DateTime.utc_now()})
      |> repo.update!()
    else
      execution
      |> Execution.status_changeset(:failed, %{
        error: %{
          "compensation_failures" =>
            Enum.map(failures, fn {:error, name, reason} ->
              %{"step" => Atom.to_string(name), "reason" => inspect(reason)}
            end)
        },
        completed_at: DateTime.utc_now()
      })
      |> repo.update!()
    end
  end

  defp run_compensation(step_def, step_record, results, workflow_id) do
    context = %{
      workflow_id: workflow_id,
      step_name: String.to_existing_atom(step_record.name),
      results: results,
      attempt: step_record.attempts
    }

    input = step_record.input || %{}

    case step_def.compensate_with do
      {mod, fun} ->
        apply(mod, fun, [input, context])

      nil ->
        :ok
    end
  rescue
    e -> {:error, Exception.message(e)}
  end
end
