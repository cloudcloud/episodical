defmodule EpisodicalWeb.Sorting do
  @moduledoc """
  Sort state for server-sorted tables, and the links that change it.

  The order is a list of `{field, direction}` pairs, most significant first.
  A plain click on a column header sorts by that column alone (flipping its
  direction if it was already the primary sort). A shift-click adds the column
  as a tie-breaker, or flips its direction if it is already part of the sort.
  """

  @enforce_keys [:order, :path]
  defstruct [:order, :path]

  @type direction :: :asc | :desc
  @type order :: [{String.t(), direction}]
  @type t :: %__MODULE__{order: order, path: (map -> String.t())}

  @doc """
  Builds the sort state from an applied Flop, keeping only `sortable` fields
  (Flop may append tie-breakers such as the primary key). `path` turns sort
  params into the URL for the page.
  """
  @spec from_flop(Flop.t(), [atom], (map -> String.t())) :: t
  def from_flop(%Flop{} = flop, sortable, path) do
    directions = flop.order_directions || []

    order =
      (flop.order_by || [])
      |> Enum.with_index()
      |> Enum.filter(fn {field, _} -> field in sortable end)
      |> Enum.map(fn {field, i} ->
        {to_string(field), normalise(Enum.at(directions, i, :asc))}
      end)

    %__MODULE__{order: order, path: path}
  end

  @doc """
  The order after a plain click on `field`: sort by it alone.
  """
  @spec replace(t, String.t()) :: order
  def replace(%__MODULE__{order: [{field, direction} | _]}, field), do: [{field, flip(direction)}]
  def replace(%__MODULE__{}, field), do: [{field, :asc}]

  @doc """
  The order after a shift-click on `field`: add it as the least significant
  sort, or flip its direction if it is already sorted.
  """
  @spec add(t, String.t()) :: order
  def add(%__MODULE__{order: order}, field) do
    if List.keymember?(order, field, 0) do
      Enum.map(order, fn
        {^field, direction} -> {field, flip(direction)}
        other -> other
      end)
    else
      order ++ [{field, :asc}]
    end
  end

  @doc """
  Where `field` sits in the current order, as `{zero_based_index, direction}`.
  """
  @spec position(t, String.t()) :: {non_neg_integer, direction} | nil
  def position(%__MODULE__{order: order}, field) do
    Enum.find_value(Enum.with_index(order), fn
      {{^field, direction}, i} -> {i, direction}
      _ -> nil
    end)
  end

  @doc """
  The URL for the page sorted by `order`.
  """
  @spec href(t, order) :: String.t()
  def href(%__MODULE__{path: path}, order), do: path.(to_params(order))

  @doc """
  Flop params (`order_by` and `order_directions`) for `order`.
  """
  @spec to_params(order) :: map
  def to_params(order) do
    %{
      "order_by" => Enum.map(order, fn {field, _} -> field end),
      "order_directions" => Enum.map(order, fn {_, direction} -> Atom.to_string(direction) end)
    }
  end

  defp flip(:asc), do: :desc
  defp flip(:desc), do: :asc

  defp normalise(direction) when direction in [:desc, :desc_nulls_first, :desc_nulls_last],
    do: :desc

  defp normalise(_), do: :asc
end
