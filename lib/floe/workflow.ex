defmodule Floe.Workflow do
  @moduledoc """
  Defines a durable workflow as a sequence of steps.

  Use this module in your workflow definitions to get the `step/2` and `step/3`
  macros. Steps are executed in the order they are defined. If a step fails
  after exhausting retries, compensation functions run in reverse order for
  all previously completed steps.

  ## Example

      defmodule MyApp.OrderWorkflow do
        use Floe.Workflow

        step :validate, MyApp.Steps.ValidateOrder

        step :charge, MyApp.Steps.ChargePayment,
          retry: [max_attempts: 5, backoff: :exponential]

        step :reserve, MyApp.Steps.ReserveInventory,
          timeout: :timer.minutes(2)

        step :notify, MyApp.Steps.SendConfirmation
      end

  ## Compensation

  Steps that implement `compensate/2` in their module are automatically
  compensated on workflow failure. You can also specify an explicit
  compensation function:

      step :charge, MyApp.Steps.ChargePayment,
        compensate_with: {MyApp.Compensations, :refund_payment}

  ## Options

    * `:retry` - Retry configuration keyword list:
      * `:max_attempts` - Maximum number of attempts (default: 3)
      * `:backoff` - Backoff strategy, `:exponential` or `:linear` (default: `:exponential`)
    * `:timeout` - Step execution timeout in milliseconds
    * `:compensate_with` - Explicit compensation function as `{module, function}` tuple.
      Falls back to the step module's `compensate/2` if implemented.
  """

  @type step_def :: %{
          name: atom(),
          module: module(),
          position: non_neg_integer(),
          compensate_with: {module(), atom()} | nil,
          retry: keyword(),
          timeout: non_neg_integer() | nil
        }

  defmacro __using__(_opts) do
    quote do
      import Floe.Workflow, only: [step: 2, step: 3]
      Module.register_attribute(__MODULE__, :floe_steps, accumulate: true)
      @before_compile Floe.Workflow
    end
  end

  @doc """
  Defines a workflow step.

  The step name must be unique within the workflow. The module must implement
  the `Floe.Step` behaviour.
  """
  defmacro step(name, module, opts \\ []) do
    quote do
      @floe_steps {unquote(name), unquote(module), unquote(opts)}
    end
  end

  defmacro __before_compile__(env) do
    steps = Module.get_attribute(env.module, :floe_steps)
    names = Enum.map(steps, &elem(&1, 0))
    dupes = names -- Enum.uniq(names)

    if dupes != [] do
      raise CompileError,
        description:
          "duplicate step names in #{inspect(env.module)}: #{inspect(Enum.uniq(dupes))}"
    end

    quote do
      @doc false
      def __floe_steps__ do
        @floe_steps
        |> Enum.reverse()
        |> Enum.with_index()
        |> Enum.map(fn {{name, module, opts}, index} ->
          compensate_with =
            case Keyword.get(opts, :compensate_with) do
              nil ->
                Code.ensure_loaded(module)

                if function_exported?(module, :compensate, 2) do
                  {module, :compensate}
                else
                  nil
                end

              {mod, fun} ->
                {mod, fun}
            end

          %{
            name: name,
            module: module,
            position: index,
            compensate_with: compensate_with,
            retry: Keyword.get(opts, :retry, []),
            timeout: Keyword.get(opts, :timeout)
          }
        end)
      end

      @doc false
      def __floe_step__(name) do
        Enum.find(__floe_steps__(), &(&1.name == name))
      end

      @doc false
      def __floe_step_count__ do
        length(__floe_steps__())
      end
    end
  end
end
