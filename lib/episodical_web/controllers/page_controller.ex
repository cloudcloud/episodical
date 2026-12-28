defmodule EpisodicalWeb.PageController do
  use EpisodicalWeb, :controller

  alias Episodical.Model
  alias EpisodicalWeb.Sorting

  # The columns the upcoming episodes can be sorted by (see sort_key/2).
  @sort_fields ["series", "air_date"]
  @default_order [{"air_date", :asc}]

  def home(conn, params) do
    order = parse_order(params)
    sorting = %Sorting{order: order, path: fn params -> ~p"/?#{params}" end}

    # The home page is often custom made,
    # so skip the default app layout.
    render(conn, :home,
      upcoming: sort(Model.list_upcoming_episodes(), order),
      sorting: sorting
    )
  end

  # Unknown fields and directions are dropped; with none left, the default
  # order is used.
  defp parse_order(params) do
    fields = List.wrap(params["order_by"])
    directions = List.wrap(params["order_directions"])

    order =
      fields
      |> Enum.with_index()
      |> Enum.filter(fn {field, _} -> field in @sort_fields end)
      |> Enum.map(fn {field, i} ->
        {field, if(Enum.at(directions, i) == "desc", do: :desc, else: :asc)}
      end)
      |> Enum.uniq_by(fn {field, _} -> field end)

    if order == [], do: @default_order, else: order
  end

  # Episodes arrive soonest first, and the sort is stable, so ties keep that
  # order.
  defp sort(episodes, order) do
    Enum.sort(episodes, fn a, b -> compare(a, b, order) != :gt end)
  end

  defp compare(_a, _b, []), do: :eq

  defp compare(a, b, [{field, direction} | rest]) do
    case {sort_key(field, a), sort_key(field, b)} do
      {same, same} -> compare(a, b, rest)
      {x, y} when x < y -> if direction == :asc, do: :lt, else: :gt
      _ -> if direction == :asc, do: :gt, else: :lt
    end
  end

  defp sort_key("series", episode), do: String.downcase(episode.episodic.title)
  defp sort_key("air_date", episode), do: DateTime.to_unix(episode.released_at)
end
