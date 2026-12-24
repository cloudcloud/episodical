defmodule EpisodicalWeb.PathsControllerTest do
  use EpisodicalWeb.ConnCase

  import Episodical.LocalFixtures

  @create_attrs %{name: "/some/path", should_auto_check: false}
  @update_attrs %{name: "/updated/path/now", should_auto_check: true}
  @invalid_attrs %{name: nil, should_auto_check: nil}

  describe "index" do
    test "displays all paths", %{conn: conn} do
      conn = get(conn, ~p"/paths")
      assert html_response(conn, 200) =~ "Listing Paths"
    end

    test "shows auto-check as an icon", %{conn: conn} do
      path_fixture(%{name: "/media/checked", should_auto_check: true})
      path_fixture(%{name: "/media/unchecked", should_auto_check: false})

      response = conn |> get(~p"/paths") |> html_response(200)

      assert response =~ ~s(title="Auto-check on")
      assert response =~ ~s(title="Auto-check off")
    end
  end

  describe "new path" do
    test "renders the form to create", %{conn: conn} do
      conn = get(conn, ~p"/paths/new")
      assert html_response(conn, 200) =~ "add a new path"
    end
  end

  describe "create path" do
    test "redirects to path when created successfully", %{conn: conn} do
      conn = post(conn, ~p"/paths", path: @create_attrs)

      assert %{id: id} = redirected_params(conn)
      assert redirected_to(conn) == ~p"/paths/#{id}"

      conn = get(conn, ~p"/paths/#{id}")
      assert html_response(conn, 200) =~ "Path <b>/some/path</b>"
    end

    test "renders errors when the change is unsuccessful", %{conn: conn} do
      conn = post(conn, ~p"/paths", path: @invalid_attrs)
      assert html_response(conn, 200) =~ "New Path"
    end
  end

  describe "edit path" do
    setup [:create_path]

    test "renders form for editing the path", %{conn: conn, path: path} do
      conn = get(conn, ~p"/paths/#{path}/edit")
      assert html_response(conn, 200) =~ "Edit Path #{path.id}"
    end
  end

  describe "update path" do
    setup [:create_path]

    test "redirects when data is valid", %{conn: conn, path: path} do
      conn = put(conn, ~p"/paths/#{path}", path: @update_attrs)
      assert redirected_to(conn) == ~p"/paths/#{path}"

      conn = get(conn, ~p"/paths/#{path}")
      response = html_response(conn, 200)

      assert response =~ @update_attrs[:name]
      assert response =~ "Path updated successfully"
    end

    test "renders errors when data is invalid", %{conn: conn, path: path} do
      conn = put(conn, ~p"/paths/#{path}", path: @invalid_attrs)
      assert html_response(conn, 200) =~ "Edit Path #{path.id}"
    end
  end

  describe "show path" do
    setup [:create_path]

    test "lists the episodics using the path", %{conn: conn, path: path} do
      episodic = Episodical.ModelFixtures.episodic_fixture(%{title: "Pathed Episodic"})
      {:ok, _} = Episodical.Model.update_episodic(episodic, %{"path_id" => path.id})

      response = conn |> get(~p"/paths/#{path}") |> html_response(200)

      assert response =~ "Pathed Episodic"
      assert response =~ ~s(href="/episodics/#{episodic.id}")
    end

    test "says when no episodics use the path", %{conn: conn, path: path} do
      response = conn |> get(~p"/paths/#{path}") |> html_response(200)
      assert response =~ "No episodics use this path yet."
    end
  end

  describe "path folders" do
    @describetag :tmp_dir
    setup [:create_series_folder]

    test "lists the folders from the last check, linking to a prefilled New Episodic",
         %{conn: conn, path: path} do
      {:ok, 1} = Episodical.Local.check_path(path)

      response = conn |> get(~p"/paths/#{path}") |> html_response(200)

      assert response =~ "Folders not loaded yet"
      assert response =~ ~s(href="/episodics/new?title=The+Wire&amp;path_id=#{path.id}")
    end

    test "says when the path hasn't been checked", %{conn: conn, path: path} do
      {:ok, path} = Episodical.Local.update_path(path, %{last_checked_at: nil})

      response = conn |> get(~p"/paths/#{path}") |> html_response(200)

      assert response =~ "been checked yet"
      refute response =~ "/episodics/new?title=The+Wire"
    end

    test "Check now checks the path in the background", %{conn: conn, path: path} do
      conn = post(conn, ~p"/paths/#{path}/check")

      assert redirected_to(conn) == ~p"/paths/#{path}"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "Audit page"
      assert Episodical.JobHelpers.wait_for_job(Episodical.Workers.PathCheck, %{"id" => path.id})

      assert %{candidates: [%{name: "The Wire"}]} = Episodical.Local.list_path_folders(path)

      assert [%{action_taken: "check_path", was_success: true, debug: debug}] =
               Episodical.Repo.all(Episodical.Audit.Log)

      assert debug =~ "1 folder not loaded yet"
    end

    test "ignores a folder, and shows it again", %{conn: conn, path: path} do
      {:ok, 1} = Episodical.Local.check_path(path)
      %{candidates: [folder]} = Episodical.Local.list_path_folders(path)
      create_link = ~s(href="/episodics/new?title=The+Wire)

      conn = post(conn, ~p"/paths/#{path}/folders/#{folder}/ignore")
      assert redirected_to(conn) == ~p"/paths/#{path}"

      response = conn |> recycle() |> get(~p"/paths/#{path}") |> html_response(200)
      refute response =~ create_link
      assert response =~ "Ignored folders"

      conn = delete(recycle(conn), ~p"/paths/#{path}/folders/#{folder}/ignore")
      assert redirected_to(conn) == ~p"/paths/#{path}"

      response = conn |> recycle() |> get(~p"/paths/#{path}") |> html_response(200)
      assert response =~ create_link
      refute response =~ "Ignored folders"
    end

    defp create_series_folder(%{tmp_dir: tmp_dir}) do
      Episodical.Repo.delete_all(Episodical.Model.Config)
      Episodical.ModelFixtures.config_fixture(:episodic_path_layout)
      Episodical.ModelFixtures.config_fixture(:episodic_video_extensions)
      File.mkdir_p!(Elixir.Path.join([tmp_dir, "The Wire", "Season 1"]))
      File.write!(Elixir.Path.join([tmp_dir, "The Wire", "Season 1", "The.Wire.S01E01.mkv"]), "")
      %{path: path_fixture(%{name: tmp_dir})}
    end
  end

  describe "delete path" do
    setup [:create_path]

    test "detaches episodics using the path", %{conn: conn, path: path} do
      episodic = Episodical.ModelFixtures.episodic_fixture()
      {:ok, _} = Episodical.Model.update_episodic(episodic, %{"path_id" => path.id})

      conn = delete(conn, ~p"/paths/#{path}")

      assert redirected_to(conn) == ~p"/paths"
      assert Episodical.Model.get_episodic!(episodic.id).path_id == nil
    end

    test "deletes the correct path", %{conn: conn, path: path} do
      conn = delete(conn, ~p"/paths/#{path}")
      assert redirected_to(conn) == ~p"/paths"

      assert_error_sent 404, fn ->
        get(conn, ~p"/paths/#{path}")
      end
    end
  end

  defp create_path(_) do
    path = path_fixture()
    %{path: path}
  end
end
