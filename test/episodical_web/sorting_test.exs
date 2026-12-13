defmodule EpisodicalWeb.SortingTest do
  use ExUnit.Case, async: true

  alias EpisodicalWeb.Sorting

  @sortable [:title, :release_year, :status]

  defp sorting(order), do: %Sorting{order: order, path: &"/things?#{Plug.Conn.Query.encode(&1)}"}

  describe "from_flop/3" do
    test "reads the applied order, normalising directions" do
      flop = %Flop{order_by: [:title, :release_year], order_directions: [:asc, :desc_nulls_last]}

      assert %Sorting{order: [{"title", :asc}, {"release_year", :desc}]} =
               Sorting.from_flop(flop, @sortable, & &1)
    end

    test "drops fields that aren't sortable, such as an appended tie-breaker" do
      flop = %Flop{order_by: [:title, :id], order_directions: [:desc, :asc]}

      assert %Sorting{order: [{"title", :desc}]} = Sorting.from_flop(flop, @sortable, & &1)
    end

    test "defaults missing directions to ascending" do
      flop = %Flop{order_by: [:status], order_directions: nil}

      assert %Sorting{order: [{"status", :asc}]} = Sorting.from_flop(flop, @sortable, & &1)
    end

    test "handles no order at all" do
      assert %Sorting{order: []} = Sorting.from_flop(%Flop{}, @sortable, & &1)
    end
  end

  describe "replace/2 (plain click)" do
    test "sorts by a new column alone, ascending" do
      assert Sorting.replace(sorting([{"title", :asc}, {"status", :desc}]), "release_year") ==
               [{"release_year", :asc}]
    end

    test "flips the primary column and drops the tie-breakers" do
      assert Sorting.replace(sorting([{"title", :asc}, {"status", :desc}]), "title") ==
               [{"title", :desc}]

      assert Sorting.replace(sorting([{"title", :desc}]), "title") == [{"title", :asc}]
    end

    test "sorts by a tie-breaker column alone, ascending" do
      assert Sorting.replace(sorting([{"title", :asc}, {"status", :desc}]), "status") ==
               [{"status", :asc}]
    end
  end

  describe "add/2 (shift-click)" do
    test "appends a new column as the least significant sort" do
      assert Sorting.add(sorting([{"title", :desc}]), "release_year") ==
               [{"title", :desc}, {"release_year", :asc}]
    end

    test "flips a column already in the sort, keeping its place" do
      order = [{"title", :asc}, {"release_year", :asc}, {"status", :desc}]

      assert Sorting.add(sorting(order), "release_year") ==
               [{"title", :asc}, {"release_year", :desc}, {"status", :desc}]
    end
  end

  test "position/2 gives the index and direction of a sorted column" do
    sorting = sorting([{"title", :asc}, {"status", :desc}])

    assert Sorting.position(sorting, "title") == {0, :asc}
    assert Sorting.position(sorting, "status") == {1, :desc}
    assert Sorting.position(sorting, "release_year") == nil
  end

  test "href/2 encodes the order as Flop params" do
    href = Sorting.href(sorting([]), [{"title", :asc}, {"status", :desc}])

    assert URI.decode(href) ==
             "/things?order_by[]=title&order_by[]=status&order_directions[]=asc&order_directions[]=desc"
  end
end
