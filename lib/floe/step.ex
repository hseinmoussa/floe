defmodule Floe.Step do
  @moduledoc """
  Behaviour for workflow steps.

  Each step receives the accumulated input (previous step outputs merged)
  and a context map containing workflow metadata.

  ## Example

      defmodule MyApp.Steps.ChargePayment do
        @behaviour Floe.Step

        @impl true
        def execute(%{amount: amount}, _context) do
          case Payments.charge(amount) do
            {:ok, charge} -> {:ok, %{charge_id: charge.id}}
            {:error, reason} -> {:error, reason}
          end
        end

        @impl true
        def compensate(_input, %{results: %{charge: %{charge_id: id}}}) do
          Payments.refund(id)
          :ok
        end
      end

  The `compensate/2` callback is optional. If implemented, it will be called
  during saga compensation when a later step fails.
  """

  @type input :: map()

  @type context :: %{
          workflow_id: String.t(),
          step_name: atom(),
          results: %{atom() => map()},
          attempt: integer()
        }

  @doc """
  Executes the step logic.

  Receives the workflow input merged with outputs from all previous steps,
  and a context map with workflow metadata.

  Return `{:ok, result_map}` on success or `{:error, reason}` on failure.
  """
  @callback execute(input(), context()) :: {:ok, map()} | {:error, term()}

  @doc """
  Compensates (rolls back) the step.

  Called during saga compensation when a later step in the workflow fails.
  Receives the same input the step received during execution, plus a context
  containing the results from all completed steps.

  Return `:ok` on success or `{:error, reason}` on failure.
  """
  @callback compensate(input(), context()) :: :ok | {:error, term()}

  @optional_callbacks [compensate: 2]
end
