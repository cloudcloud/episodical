defmodule EpisodicalWeb.PageControllerTest do
  use EpisodicalWeb.ConnCase, async: true

  import Phoenix.Template
  import Episodical.ModelFixtures

  test "GET /", %{conn: conn} do
    conn = get(conn, ~p"/")
    assert html_response(conn, 200) =~ "Episodics"
  end

  test "pressing e, a, or d opens Episodics, Artists, or Documents", %{conn: conn} do
    response = conn |> get(~p"/") |> html_response(200)

    assert response =~ ~r/<a[^>]*href="\/episodics"[^>]*aria-keyshortcuts="e"/
    assert response =~ ~r/<a[^>]*href="\/artists"[^>]*aria-keyshortcuts="a"/
    assert response =~ ~r/<a[^>]*href="\/documents"[^>]*aria-keyshortcuts="d"/
  end

  test "renders the home view" do
    html =
      render_to_string(EpisodicalWeb.PageHTML, "home", "html",
        flash: %{},
        upcoming: []
      )

    assert html =~ "Upcoming episodes"
    assert html =~ "No upcoming episodes found."
  end

  test "lists the next upcoming episode per episodic", %{conn: conn} do
    today = DateTime.new!(Date.utc_today(), ~T[00:00:00])

    survivor = episodic_fixture(%{title: "Survivor Series Test"})
    expanse = episodic_fixture(%{title: "Expanse Series Test"})

    episode_fixture(%{
      episodic_id: survivor.id,
      title: "Survivor Later",
      released_at: DateTime.add(today, 14, :day)
    })

    episode_fixture(%{
      episodic_id: survivor.id,
      title: "Survivor First",
      released_at: DateTime.add(today, 2, :day)
    })

    episode_fixture(%{
      episodic_id: expanse.id,
      title: "Expanse First",
      released_at: DateTime.add(today, 5, :day)
    })

    # Already aired, so it must not appear.
    episode_fixture(%{
      episodic_id: expanse.id,
      title: "Expanse Past",
      released_at: DateTime.add(today, -1, :day)
    })

    html = get(conn, ~p"/") |> html_response(200)

    assert html =~ "Survivor First"
    assert html =~ "Expanse First"
    refute html =~ "Survivor Later"
    refute html =~ "Expanse Past"

    # Every row is clickable through to that Episodic's page.
    assert html =~ "hover:cursor-pointer"
    assert html =~ ~s(/episodics/#{survivor.id})
  end

  test "sorts the upcoming episodes by Series or Air Date", %{conn: conn} do
    today = DateTime.new!(Date.utc_today(), ~T[00:00:00])

    # Alphabetical and air date orders all differ, and "alpha" is lowercase
    for {title, days} <- [{"alpha", 3}, {"Bravo", 1}, {"Charlie", 2}] do
      episodic = episodic_fixture(%{title: title})

      episode_fixture(%{
        episodic_id: episodic.id,
        title: "#{title} next",
        released_at: DateTime.add(today, days, :day)
      })
    end

    order = fn params ->
      html = conn |> get(~p"/?#{params}") |> html_response(200)
      ~w(alpha Bravo Charlie) |> Enum.sort_by(&:binary.match(html, "#{&1} next"))
    end

    sort = fn field, direction -> %{order_by: [field], order_directions: [direction]} end

    # Soonest first by default
    assert order.(%{}) == ~w(Bravo Charlie alpha)
    assert order.(sort.("air_date", "desc")) == ~w(alpha Charlie Bravo)
    assert order.(sort.("series", "asc")) == ~w(alpha Bravo Charlie)
    assert order.(sort.("series", "desc")) == ~w(Charlie Bravo alpha)
    # Unknown fields fall back to the default
    assert order.(sort.("title", "desc")) == ~w(Bravo Charlie alpha)

    # The headers link to the sorts, and Air Date is marked as the current one
    html = conn |> get(~p"/") |> html_response(200)
    assert html =~ ~s(href="/?order_by[]=series&amp;order_directions[]=asc")
    assert html =~ ~s(href="/?order_by[]=air_date&amp;order_directions[]=desc")
    assert html =~ ~r/aria-sort="ascending"[^>]*>\s*<a[^>]*air_date/
  end
end
