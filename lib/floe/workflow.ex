defmodule Floe.Workflow do
  @moduledoc """
  Defines a durable workflow with steps, parallel execution, conditionals, and signals.

  Use this module in your workflow definitions to get the `step/2`, `step/3`,
  `parallel/1`, and `wait_for/1` macros.

  ## Example

      defmodule MyApp.OrderWorkflow do
        use Floe.Workflow

        step :validate, MyApp.Steps.ValidateOrder

        parallel do
          step :charge, MyApp.Steps.ChargePayment
          step :reserve, MyApp.Steps.ReserveInventory
        end

        step :notify, MyApp.Steps.SendConfirmation
      end

  ## Parallel Steps

  Steps inside a `parallel` block run concurrently. The workflow waits for
  all parallel steps to complete before advancing to the next group.

  ## Conditional Steps

  Use the `when:` option to conditionally execute a step. The function
  receives `(input, context)` and should return a boolean.

      step :premium_notify, MyApp.Steps.PremiumNotify,
        when: fn input, _ctx -> input["tier"] == "premium" end

  ## Wait for External Signals

  Use `wait_for` to pause the workflow until an external signal arrives.
  Resume with `Floe.signal(workflow_id, :signal_name, data)`.

      wait_for :approval
      step :process, MyApp.Steps.ProcessApproval

  ## Options

    * `:retry` - Retry configuration keyword list
    * `:timeout` - Step execution timeout in milliseconds
    * `:compensate_with` - Explicit compensation function as `{module, function}` tuple
    * `:when` - Condition function `fn(input, context) -> boolean` to skip step
  """

  @type step_def :: %{
          name: atom(),
          module: module() | nil,
          position: non_neg_integer(),
          group: non_neg_integer(),
          type: :step | :signal,
          compensate_with: {module(), atom()} | nil,
          retry: keyword(),
          timeout: non_neg_integer() | nil,
          when: boolean() | nil
        }

  defmacro __using__(_opts) do
    quote do
      import Floe.Workflow, only: [step: 2, step: 3, parallel: 1, wait_for: 1, wait_for: 2]
      Module.register_attribute(__MODULE__, :floe_steps, accumulate: true)
      Module.register_attribute(__MODULE__, :floe_when_steps, accumulate: true)
      @floe_current_parallel nil
      @floe_parallel_id 0
      @before_compile Floe.Workflow
    end
  end

  @doc """
  Defines a workflow step.
  """
  defmacro step(name, module, opts \\ []) do
    when_ast = Keyword.get(opts, :when)
    opts_without_when = Keyword.delete(opts, :when)

    if when_ast do
      quote do
        @floe_steps {unquote(name), unquote(module), unquote(opts_without_when),
                     @floe_current_parallel}
        @floe_when_steps unquote(name)

        @doc false
        def __floe_when__(unquote(name), input, context) do
          func = unquote(when_ast)
          func.(input, context)
        end
      end
    else
      quote do
        @floe_steps {unquote(name), unquote(module), unquote(opts_without_when),
                     @floe_current_parallel}
      end
    end
  end

  @doc """
  Groups steps for parallel execution.
  """
  defmacro parallel(do: block) do
    quote do
      @floe_parallel_id @floe_parallel_id + 1
      @floe_current_parallel @floe_parallel_id
      unquote(block)
      @floe_current_parallel nil
    end
  end

  @doc """
  Pauses the workflow until an external signal arrives.
  """
  defmacro wait_for(signal_name, _opts \\ []) do
    quote do
      @floe_steps {unquote(signal_name), :__floe_signal__, [], @floe_current_parallel}
    end
  end

  defmacro __before_compile__(env) do
    steps = Module.get_attribute(env.module, :floe_steps)
    when_steps = Module.get_attribute(env.module, :floe_when_steps) || []

    names = Enum.map(steps, &elem(&1, 0))
    dupes = names -- Enum.uniq(names)

    if dupes != [] do
      raise CompileError,
        description:
          "duplicate step names in #{inspect(env.module)}: #{inspect(Enum.uniq(dupes))}"
    end

    # Process steps at compile time (outside quote) to compute groups
    raw_steps = Enum.reverse(steps)

    {grouped, _, _} =
      Enum.reduce(raw_steps, {[], 0, nil}, fn {_name, _mod, _opts, par_id} = step,
                                              {acc, group, prev_par} ->
        cond do
          par_id == nil ->
            new_group = if prev_par != nil, do: group + 1, else: group
            {[{step, new_group} | acc], new_group + 1, nil}

          par_id != prev_par ->
            new_group = if prev_par != nil, do: group + 1, else: group
            {[{step, new_group} | acc], new_group, par_id}

          true ->
            {[{step, group} | acc], group, par_id}
        end
      end)

    step_list =
      grouped
      |> Enum.reverse()
      |> Enum.with_index()

    # Build step defs without functions (safe to escape)
    step_defs =
      Enum.map(step_list, fn {{{name, module, opts, _par_id}, group}, position} ->
        {type, actual_module} =
          if module == :__floe_signal__ do
            {:signal, nil}
          else
            {:step, module}
          end

        compensate_with =
          if actual_module do
            case Keyword.get(opts, :compensate_with) do
              nil ->
                Code.ensure_loaded(actual_module)

                if function_exported?(actual_module, :compensate, 2) do
                  {actual_module, :compensate}
                else
                  nil
                end

              {mod, fun} ->
                {mod, fun}
            end
          else
            nil
          end

        has_when = name in when_steps

        %{
          name: name,
          module: actual_module,
          position: position,
          group: group,
          type: type,
          compensate_with: compensate_with,
          retry: Keyword.get(opts, :retry, []),
          timeout: Keyword.get(opts, :timeout),
          when: has_when
        }
      end)

    escaped_defs = Macro.escape(step_defs)

    quote do
      # Catch-all for steps without when: conditions
      @doc false
      def __floe_when__(_, _, _), do: true

      @doc false
      def __floe_steps__, do: unquote(escaped_defs)

      @doc false
      def __floe_step__(name) do
        Enum.find(__floe_steps__(), &(&1.name == name))
      end

      @doc false
      def __floe_step_count__ do
        length(__floe_steps__())
      end

      @doc false
      def __floe_groups__ do
        __floe_steps__()
        |> Enum.group_by(& &1.group)
        |> Enum.sort_by(&elem(&1, 0))
        |> Enum.map(&elem(&1, 1))
      end
    end
  end
end
