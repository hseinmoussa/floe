if Code.ensure_loaded?(Phoenix.LiveView) do
  defmodule Floe.Dashboard.Queries do
    @moduledoc """
    Composable Ecto queries for the Floe Dashboard.

    All functions are public and individually callable, so you can
    build your own custom queries by piping them together.

    ## Example

        import Floe.Dashboard.Queries

        base_query()
        |> filter_by_status(:failed)
        |> search("order")
        |> order_by_recent()
        |> paginate(1, 10)
        |> Floe.Config.repo().all()
    """

    import Ecto.Query

    alias Floe.Execution
    alias Floe.StepRecord

    @doc """
    Base query for executions.
    """
    def base_query do
      from(e in Execution)
    end

    @doc """
    Preload steps ordered by position.
    """
    def with_steps(query) do
      steps_query = from(s in StepRecord, order_by: s.position)
      from(e in query, preload: [steps: ^steps_query])
    end

    @doc """
    Filter executions by status.
    """
    def filter_by_status(query, nil), do: query
    def filter_by_status(query, ""), do: query

    def filter_by_status(query, status) when is_binary(status) do
      filter_by_status(query, String.to_existing_atom(status))
    end

    def filter_by_status(query, status) when is_atom(status) do
      from(e in query, where: e.status == ^status)
    end

    @doc """
    Search executions by name or ID (case-insensitive).
    """
    def search(query, nil), do: query
    def search(query, ""), do: query

    def search(query, term) when is_binary(term) do
      pattern = "%#{term}%"

      from(e in query,
        where:
          ilike(e.name, ^pattern) or
            ilike(type(e.id, :string), ^pattern)
      )
    end

    @doc """
    Order by most recently created first.
    """
    def order_by_recent(query) do
      from(e in query, order_by: [desc: e.inserted_at])
    end

    @doc """
    Paginate results with offset/limit.
    """
    def paginate(query, page, per_page) when page >= 1 and per_page >= 1 do
      offset = (page - 1) * per_page
      from(e in query, offset: ^offset, limit: ^per_page)
    end

    @doc """
    Count matching records.
    """
    def count(query) do
      from(e in query, select: count(e.id))
    end

    @doc """
    Get execution counts grouped by status.

    Returns a map like `%{running: 5, completed: 12, failed: 1}`.
    """
    def count_by_status do
      repo = Floe.Config.repo()

      from(e in Execution,
        group_by: e.status,
        select: {e.status, count(e.id)}
      )
      |> repo.all()
      |> Map.new()
    end

    @doc """
    List executions with filtering, searching, ordering, and pagination.

    ## Options

      * `:status` - filter by status atom or string
      * `:search` - search term for name/id
      * `:page` - page number (default: 1)
      * `:per_page` - results per page (default: 20)

    Returns `{executions, total_count}`.
    """
    def list_executions(opts \\ []) do
      repo = Floe.Config.repo()
      status = Keyword.get(opts, :status)
      search_term = Keyword.get(opts, :search)
      page = Keyword.get(opts, :page, 1)
      per_page = Keyword.get(opts, :per_page, 20)

      base =
        base_query()
        |> filter_by_status(status)
        |> search(search_term)

      total = repo.one(count(base))

      executions =
        base
        |> order_by_recent()
        |> paginate(page, per_page)
        |> with_steps()
        |> repo.all()

      {executions, total}
    end

    @doc """
    Get a single execution by ID with preloaded steps.

    Returns `{:ok, execution}` or `{:error, :not_found}`.
    """
    def get_execution(id) do
      repo = Floe.Config.repo()

      case base_query()
           |> where([e], e.id == ^id)
           |> with_steps()
           |> repo.one() do
        nil -> {:error, :not_found}
        execution -> {:ok, execution}
      end
    end
  end
end
