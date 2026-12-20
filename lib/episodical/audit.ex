defmodule Episodical.Audit do
  @moduledoc """
  The Audit context.
  """

  import Ecto.Query, warn: false
  alias Episodical.Repo

  alias Episodical.Audit.Log

  @doc """
  Returns the list of logs, newest first.

  ## Examples

      iex> list_logs()
      [%Log{}, ...]

  """
  def list_logs do
    Log
    |> order_by([l], desc: l.inserted_at, desc: l.id)
    |> Repo.all()
  end

  @doc """
  Returns one page of logs, newest first, and the `Flop.Meta` describing it.

  Takes Flop's `page` and `page_size` params; any other param is ignored. A
  page size outside `Log.page_sizes/0` falls back to `Log.default_page_size/0`,
  and an invalid page falls back to the first. A page past the end shows the
  last page.
  """
  @spec list_logs_paged(map) :: {[Log.t()], Flop.Meta.t()}
  def list_logs_paged(params) do
    page_sizes = Enum.map(Log.page_sizes(), &to_string/1)

    params =
      params
      |> Map.take(["page", "page_size"])
      |> Map.reject(fn {key, value} -> key == "page_size" and value not in page_sizes end)

    case run_logs_page(params) do
      {[], %Flop.Meta{total_pages: last, current_page: page}} when last > 0 and page > last ->
        run_logs_page(Map.put(params, "page", last))

      result ->
        result
    end
  end

  defp run_logs_page(params) do
    {:ok, result} = Flop.validate_and_run(Log, params, for: Log, replace_invalid_params: true)
    result
  end

  @doc """
  Gets a single log.

  Raises `Ecto.NoResultsError` if the Log does not exist.

  ## Examples

      iex> get_log!(123)
      %Log{}

      iex> get_log!(456)
      ** (Ecto.NoResultsError)

  """
  def get_log!(id), do: Repo.get!(Log, id)

  @doc """
  Creates a log.

  ## Examples

      iex> create_log(%{field: value})
      {:ok, %Log{}}

      iex> create_log(%{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def create_log(attrs \\ %{}) do
    %Log{}
    |> Log.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Updates a log.

  ## Examples

      iex> update_log(log, %{field: new_value})
      {:ok, %Log{}}

      iex> update_log(log, %{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def update_log(%Log{} = log, attrs) do
    log
    |> Log.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Deletes a log.

  ## Examples

      iex> delete_log(log)
      {:ok, %Log{}}

      iex> delete_log(log)
      {:error, %Ecto.Changeset{}}

  """
  def delete_log(%Log{} = log) do
    Repo.delete(log)
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking log changes.

  ## Examples

      iex> change_log(log)
      %Ecto.Changeset{data: %Log{}}

  """
  def change_log(%Log{} = log, attrs \\ %{}) do
    Log.changeset(log, attrs)
  end

  alias Episodical.Audit.Event

  @doc """
  Returns the list of events.

  ## Examples

      iex> list_events()
      [%Event{}, ...]

  """
  def list_events do
    Repo.all(Event)
  end

  @doc """
  Gets a single event.

  Raises `Ecto.NoResultsError` if the Event does not exist.

  ## Examples

      iex> get_event!(123)
      %Event{}

      iex> get_event!(456)
      ** (Ecto.NoResultsError)

  """
  def get_event!(id), do: Repo.get!(Event, id)

  @doc """
  Creates a event.

  ## Examples

      iex> create_event(%{field: value})
      {:ok, %Event{}}

      iex> create_event(%{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def create_event(attrs \\ %{}) do
    %Event{}
    |> Event.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Updates a event.

  ## Examples

      iex> update_event(event, %{field: new_value})
      {:ok, %Event{}}

      iex> update_event(event, %{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def update_event(%Event{} = event, attrs) do
    event
    |> Event.changeset(attrs)
    |> Repo.update()
  end

  @doc """
  Deletes a event.

  ## Examples

      iex> delete_event(event)
      {:ok, %Event{}}

      iex> delete_event(event)
      {:error, %Ecto.Changeset{}}

  """
  def delete_event(%Event{} = event) do
    Repo.delete(event)
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking event changes.

  ## Examples

      iex> change_event(event)
      %Ecto.Changeset{data: %Event{}}

  """
  def change_event(%Event{} = event, attrs \\ %{}) do
    Event.changeset(event, attrs)
  end
end
