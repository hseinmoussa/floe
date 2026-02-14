defmodule Floe.Engine do
  @moduledoc """
  Core execution engine for Floe workflows.

  Handles starting workflows, advancing steps through groups, managing
  parallel execution, conditional skipping, signal handling, and delays.
  """

  import Ecto.Query
  alias Floe.{Config, Execution, StepRecord}

  @doc """
  Starts a new workflow execution.

  ## Options

    * `:delay` - Delay in seconds before the first step runs
    * `:scheduled_at` - DateTime when the first step should run
  """
  def start(workflow_module, input, opts \\ [])
      when is_atom(workflow_module) and is_map(input) do
    repo = Config.repo()
    steps = workflow_module.__floe_steps__()

    delay = Keyword.get(opts, :delay)
    scheduled_at = Keyword.get(opts, :scheduled_at)

    schedule_opts =
      cond do
        delay -> %{schedule_in: delay}
        scheduled_at -> %{scheduled_at: scheduled_at}
        true -> %{}
      end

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
          group: step_def.group,
          type: Atom.to_string(step_def.type),
          input: input
        }
        |> StepRecord.create_changeset()
        |> repo.insert!()
      end)

      # Pending if delayed, running otherwise
      status = if delay || scheduled_at, do: :pending, else: :running

      execution
      |> Execution.status_changeset(status, %{started_at: DateTime.utc_now()})
      |> repo.update!()

      # Process first group
      first_group = if steps == [], do: nil, else: hd(steps).group

      if first_group != nil,
        do: process_group(execution.id, workflow_module, first_group, schedule_opts)

      # Re-fetch to get latest state (inline Oban may have completed everything)
      repo.get!(Execution, execution.id)
      |> repo.preload(steps: from(s in StepRecord, order_by: s.position))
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

      %{status: status} = execution when status in [:pending, :running, :waiting] ->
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
  Advances the workflow after a step completes.

  Checks if all steps in the completed step's group are done. If so,
  processes the next group. Uses row-level locking to handle concurrent
  parallel step completions safely.
  """
  def advance(workflow_id, workflow_module, completed_step_name, output) do
    repo = Config.repo()

    repo.transaction(fn ->
      # Lock execution row to prevent race conditions with parallel steps
      execution =
        repo.one!(
          from(e in Execution,
            where: e.id == ^workflow_id,
            lock: "FOR UPDATE"
          )
        )

      # Mark step completed
      step_name_str = Atom.to_string(completed_step_name)

      step_record =
        repo.one!(
          from(s in StepRecord,
            where: s.workflow_id == ^workflow_id,
            where: s.name == ^step_name_str
          )
        )

      step_record
      |> StepRecord.status_changeset(:completed, %{
        output: output,
        completed_at: DateTime.utc_now()
      })
      |> repo.update!()

      # Check group completion
      step_def = workflow_module.__floe_step__(completed_step_name)
      current_group = step_def.group

      if all_group_steps_done?(workflow_id, workflow_module, current_group) do
        next_group = next_group_num(workflow_module, current_group)

        if next_group do
          process_group(workflow_id, workflow_module, next_group)
        else
          # All groups done — complete workflow
          execution
          |> Execution.status_changeset(:completed, %{
            output: output,
            completed_at: DateTime.utc_now()
          })
          |> repo.update!()
        end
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

  @doc """
  Delivers an external signal to a waiting workflow.

  Finds the step waiting for this signal, marks it completed with the
  provided data, and advances the workflow.
  """
  def signal(workflow_id, signal_name, data \\ %{}) do
    repo = Config.repo()

    repo.transaction(fn ->
      # Lock execution
      execution =
        repo.one!(
          from(e in Execution,
            where: e.id == ^workflow_id,
            lock: "FOR UPDATE"
          )
        )

      signal_name_str = Atom.to_string(signal_name)

      step_record =
        repo.one(
          from(s in StepRecord,
            where: s.workflow_id == ^workflow_id,
            where: s.name == ^signal_name_str,
            where: s.status == :waiting
          )
        )

      if step_record == nil do
        repo.rollback(:signal_not_found)
      end

      # Resolve workflow module
      workflow_module = resolve_module(execution.name)

      # Mark signal step completed
      step_record
      |> StepRecord.status_changeset(:completed, %{
        output: data,
        completed_at: DateTime.utc_now()
      })
      |> repo.update!()

      # Check group completion
      step_def = workflow_module.__floe_step__(signal_name)
      current_group = step_def.group

      if all_group_steps_done?(workflow_id, workflow_module, current_group) do
        # Transition back to running if waiting
        if execution.status == :waiting do
          execution
          |> Execution.status_changeset(:running)
          |> repo.update!()
        end

        next_group = next_group_num(workflow_module, current_group)

        if next_group do
          process_group(workflow_id, workflow_module, next_group)
        else
          execution
          |> Execution.status_changeset(:completed, %{
            output: data,
            completed_at: DateTime.utc_now()
          })
          |> repo.update!()
        end
      end

      repo.get!(Execution, workflow_id)
      |> repo.preload(steps: from(s in StepRecord, order_by: s.position))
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
          where: s.status in [:completed, :skipped],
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

    results = build_results_map(workflow_id)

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

  # --- Private helpers ---

  defp process_group(workflow_id, workflow_module, group_num, schedule_opts \\ %{}) do
    repo = Config.repo()
    steps = workflow_module.__floe_steps__()
    group_step_defs = Enum.filter(steps, &(&1.group == group_num))

    if group_step_defs == [] do
      # No steps in group (shouldn't happen), complete workflow
      execution = repo.get!(Execution, workflow_id)
      last_output = get_last_output(workflow_id)

      execution
      |> Execution.status_changeset(:completed, %{
        output: last_output,
        completed_at: DateTime.utc_now()
      })
      |> repo.update!()
    else
      input = build_step_input(workflow_id)
      context = %{workflow_id: workflow_id, results: build_results_map(workflow_id)}

      {enqueued, waiting} =
        Enum.reduce(group_step_defs, {0, 0}, fn step_def, {enq, wait} ->
          cond do
            # Check when: condition — skip if false
            step_def.when and not workflow_module.__floe_when__(step_def.name, input, context) ->
              skip_step(workflow_id, step_def.name)
              {enq, wait}

            # Signal step — mark as waiting
            step_def.type == :signal ->
              wait_step(workflow_id, step_def.name)
              {enq, wait + 1}

            # Regular step — enqueue Oban job
            true ->
              enqueue_step(workflow_id, workflow_module, step_def.name, schedule_opts)
              {enq + 1, wait}
          end
        end)

      cond do
        enqueued == 0 and waiting == 0 ->
          # All skipped, auto-advance to next group
          next = next_group_num(workflow_module, group_num)

          if next do
            process_group(workflow_id, workflow_module, next)
          else
            execution = repo.get!(Execution, workflow_id)
            last_output = get_last_output(workflow_id)

            execution
            |> Execution.status_changeset(:completed, %{
              output: last_output,
              completed_at: DateTime.utc_now()
            })
            |> repo.update!()
          end

        enqueued == 0 and waiting > 0 ->
          # Only signal steps, set execution to waiting
          execution = repo.get!(Execution, workflow_id)

          if execution.status in [:running, :pending] do
            execution
            |> Execution.status_changeset(:waiting)
            |> repo.update!()
          end

        true ->
          :ok
      end
    end
  end

  defp all_group_steps_done?(workflow_id, workflow_module, group_num) do
    repo = Config.repo()
    group_step_defs = Enum.filter(workflow_module.__floe_steps__(), &(&1.group == group_num))

    Enum.all?(group_step_defs, fn step_def ->
      record =
        repo.one!(
          from(s in StepRecord,
            where: s.workflow_id == ^workflow_id,
            where: s.name == ^Atom.to_string(step_def.name)
          )
        )

      record.status in [:completed, :skipped]
    end)
  end

  defp next_group_num(workflow_module, current_group) do
    all_groups =
      workflow_module.__floe_steps__()
      |> Enum.map(& &1.group)
      |> Enum.uniq()
      |> Enum.sort()

    idx = Enum.find_index(all_groups, &(&1 == current_group))

    if idx != nil and idx + 1 < length(all_groups) do
      Enum.at(all_groups, idx + 1)
    else
      nil
    end
  end

  defp skip_step(workflow_id, step_name) do
    repo = Config.repo()

    repo.one!(
      from(s in StepRecord,
        where: s.workflow_id == ^workflow_id,
        where: s.name == ^Atom.to_string(step_name)
      )
    )
    |> StepRecord.status_changeset(:skipped, %{completed_at: DateTime.utc_now()})
    |> repo.update!()
  end

  defp wait_step(workflow_id, step_name) do
    repo = Config.repo()

    repo.one!(
      from(s in StepRecord,
        where: s.workflow_id == ^workflow_id,
        where: s.name == ^Atom.to_string(step_name)
      )
    )
    |> StepRecord.status_changeset(:waiting, %{started_at: DateTime.utc_now()})
    |> repo.update!()
  end

  defp build_results_map(workflow_id) do
    repo = Config.repo()

    completed_steps =
      repo.all(
        from(s in StepRecord,
          where: s.workflow_id == ^workflow_id,
          where: s.status in [:completed, :skipped],
          order_by: s.position
        )
      )

    Map.new(completed_steps, fn step ->
      {String.to_existing_atom(step.name), step.output || %{}}
    end)
  end

  defp get_last_output(workflow_id) do
    repo = Config.repo()

    last =
      repo.one(
        from(s in StepRecord,
          where: s.workflow_id == ^workflow_id,
          where: s.status == :completed,
          order_by: [desc: s.position],
          limit: 1
        )
      )

    if last, do: last.output, else: %{}
  end

  defp enqueue_step(workflow_id, workflow_module, step_name, schedule_opts \\ %{}) do
    args = %{
      workflow_id: workflow_id,
      workflow_module: inspect(workflow_module),
      step_name: Atom.to_string(step_name)
    }

    oban_opts = Enum.to_list(schedule_opts)
    changeset = Floe.Worker.new(args, oban_opts)

    Oban.insert!(Config.oban_name(), changeset)
  end

  defp resolve_module(name_str) do
    name_str
    |> String.replace_leading("Elixir.", "")
    |> then(&("Elixir." <> &1))
    |> String.to_existing_atom()
  end

  defp serialize_error(error) when is_binary(error), do: %{"message" => error}
  defp serialize_error(error) when is_atom(error), do: %{"message" => Atom.to_string(error)}
  defp serialize_error(error) when is_map(error), do: error
  defp serialize_error(error), do: %{"message" => inspect(error)}
end
