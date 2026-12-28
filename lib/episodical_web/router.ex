defmodule EpisodicalWeb.Router do
  use EpisodicalWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {EpisodicalWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  # Every Episodic page shows the library totals in its footer.
  pipeline :episodics do
    plug :assign_episodic_summary
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  scope "/", EpisodicalWeb do
    pipe_through :browser

    get "/", PageController, :home

    resources "/artists", ArtistController do
      resources "/associate", ArtistAssociateController, only: [:show, :create]

      get "/refresh", ArtistController, :refresh
      post "/albums/:album_id/include", ArtistController, :include_album
      delete "/albums/:album_id/include", ArtistController, :exclude_album
    end

    resources "/documents", DocumentController

    resources "/providers", ProviderController do
      delete "/delete_token/:id", ProviderController, :delete_token
    end

    resources "/config", ConfigController, only: [:index, :edit, :update]

    resources "/paths", PathsController do
      post "/check", PathsController, :check
      post "/folders/:folder_id/ignore", PathsController, :ignore_folder
      delete "/folders/:folder_id/ignore", PathsController, :unignore_folder
    end

    get "/audit", AuditController, :index
  end

  scope "/", EpisodicalWeb do
    pipe_through [:browser, :episodics]

    resources "/episodics", EpisodicController do
      resources "/associate", EpisodicAssociateController, only: [:show, :create]

      get "/refresh", EpisodicController, :refresh
      delete "/files/:file_id", EpisodicController, :unmatch_file
    end
  end

  defp assign_episodic_summary(conn, _opts) do
    assign(conn, :episodic_summary, Episodical.Model.episodic_summary())
  end

  # Other scopes may use custom stacks.
  # scope "/api", EpisodicalWeb do
  #   pipe_through :api
  # end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:episodical, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: EpisodicalWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end
end
