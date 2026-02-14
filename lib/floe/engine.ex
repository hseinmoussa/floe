defmodule Floe.Engine do
  @moduledoc """
  Core execution engine for Floe workflows.

  The engine handles starting workflows, advancing steps, and managing
  the workflow lifecycle. It coordinates with Oban for durable job execution.
  """

  import Ecto.Query
  alias Floe.{Config, Execution, StepRecord}

  @doc """
  Starts a new workflow execution.

  Creates the execution record and all step records, then enqueues
  the first step as an Oban job.
  """
  def start(workflow_module, input) when is_atom(workflow_module) and is_map(input) do
    repo = Config.repo()
    steps = workflow_module.__floe_steps__()

    repo.transaction(fn ->
      execution =
        %{name: inspect(workflow_module), input: input}
        |> Execution.create_changeset()
        |> repo.insert!()

      Enum.each(steps, fn step_def ->
        %{
          workflow_id: execution.id,
          name: Atom.to_string(step_def.name),
          position: step_def.position,
          input: input
        }
        |> StepRecord.create_changeset()
        |> repo.insert!()
      end)

      execution =
        execution
        |> Execution.status_changeset(:running, %{started_at: DateTime.utc_now()})
        |> repo.update!()

      first_step = List.first(steps)
      enqueue_step(execution.id, workflow_module, first_step.name)

      repo.preload(execution, steps: from(s in StepRecord, order_by: s.position))
    end)
  end

  @doc """
  Gets a workflow execution by ID with all steps loaded.
  """
  def get(workflow_id) do
    repo = Config.repo()

    case repo.get(Execution, workflow_id) do
      nil ->
        {:error, :not_found}

      execution ->
        execution = repo.preload(execution, steps: from(s in StepRecord, order_by: s.position))
        {:ok, execution}
    end
  end

  @doc """
  Cancels a running workflow.
  """
  def cancel(workflow_id) do
    repo = Config.repo()

    case repo.get(Execution, workflow_id) do
      nil ->
        {:error, :not_found}

      %{status: status} = execution when status in [:pending, :running] ->
        execution =
          execution
          |> Execution.status_changeset(:cancelled, %{completed_at: DateTime.utc_now()})
          |> repo.update!()

        {:ok, execution}

      _execution ->
        {:error, :not_cancellable}
    end
  end

  @doc """
  Advances the workflow to the next step after a step completes.

  Called by the Oban worker after successful step execution.
  """
  def advance(workflow_id, workflow_module, completed_step_name, output) do
    repo = Config.repo()

    repo.transaction(fn ->
      execution =
        repo.get!(Execution, workflow_id)
        |> repo.preload(steps: from(s in StepRecord, order_by: s.position))

      step_record =
        Enum.find(execution.steps, &(&1.name == Atom.to_string(completed_step_name)))

      step_record
      |> StepRecord.status_changeset(:completed, %{
        output: output,
        completed_at: DateTime.utc_now()
      })
      |> repo.update!()

      steps = workflow_module.__floe_steps__()
      current_idx = Enum.find_index(steps, &(&1.name == completed_step_name))
      next_step = Enum.at(steps, current_idx + 1)

      if next_step do
        enqueue_step(workflow_id, workflow_module, next_step.name)
      else
        execution
        |> Execution.status_changeset(:completed, %{
          output: output,
          completed_at: DateTime.utc_now()
        })
        |> repo.update!()
      end
    end)
  end

  @doc """
  Marks a step as failed and triggers compensation if retries are exhausted.
  """
  def fail(workflow_id, workflow_module, failed_step_name, error) do
    repo = Config.repo()

    repo.transaction(fn ->
      execution = repo.get!(Execution, workflow_id)

      step_record =
        repo.one!(
          from(s in StepRecord,
            where: s.workflow_id == ^workflow_id,
            where: s.name == ^Atom.to_string(failed_step_name)
          )
        )

      step_def = workflow_module.__floe_step__(failed_step_name)
      max_attempts = Keyword.get(step_def.retry, :max_attempts, 3)

      if step_record.attempts < max_attempts do
        step_record
        |> StepRecord.status_changeset(:pending, %{
          attempts: step_record.attempts + 1,
          error: serialize_error(error)
        })
        |> repo.update!()

        enqueue_step(workflow_id, workflow_module, failed_step_name)
      else
        step_record
        |> StepRecord.status_changeset(:failed, %{
          error: serialize_error(error),
          completed_at: DateTime.utc_now()
        })
        |> repo.update!()

        execution
        |> Execution.status_changeset(:compensating, %{
          error: serialize_error(error)
        })
        |> repo.update!()

        Floe.Compensator.compensate(workflow_id, workflow_module)
      end
    end)
  end

  @doc false
  def build_step_input(workflow_id) do
    repo = Config.repo()

    execution = repo.get!(Execution, workflow_id)

    completed_steps =
      repo.all(
        from(s in StepRecord,
          where: s.workflow_id == ^workflow_id,
          where: s.status == :completed,
          order_by: s.position
        )
      )

    Enum.reduce(completed_steps, execution.input || %{}, fn step, acc ->
      Map.merge(acc, step.output || %{})
    end)
  end

  @doc false
  def build_context(workflow_id, step_name) do
    repo = Config.repo()

    completed_steps =
      repo.all(
        from(s in StepRecord,
          where: s.workflow_id == ^workflow_id,
          where: s.status == :completed,
          order_by: s.position
        )
      )

    results =
      Map.new(completed_steps, fn step ->
        {String.to_existing_atom(step.name), step.output || %{}}
      end)

    step_record =
      repo.one(
        from(s in StepRecord,
          where: s.workflow_id == ^workflow_id,
          where: s.name == ^Atom.to_string(step_name)
        )
      )

    %{
      workflow_id: workflow_id,
      step_name: step_name,
      results: results,
      attempt: (step_record && step_record.attempts) || 0
    }
  end

  defp enqueue_step(workflow_id, workflow_module, step_name) do
    changeset =
      Floe.Worker.new(%{
        workflow_id: workflow_id,
        workflow_module: inspect(workflow_module),
        step_name: Atom.to_string(step_name)
      })

    Oban.insert!(Config.oban_name(), changeset)
  end

  defp serialize_error(error) when is_binary(error), do: %{"message" => error}
  defp serialize_error(error) when is_atom(error), do: %{"message" => Atom.to_string(error)}
  defp serialize_error(error) when is_map(error), do: error
  defp serialize_error(error), do: %{"message" => inspect(error)}
end
