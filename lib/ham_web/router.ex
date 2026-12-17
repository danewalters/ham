defmodule HamWeb.Router do
  use HamWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {HamWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  scope "/", HamWeb do
    pipe_through :browser

    # One live_session so the sticky wireless set keeps playing while you
    # move between pages.
    live_session :listening, on_mount: HamWeb.Listening do
      live "/", LibraryLive, :index
      live "/stations/new", LibraryLive, :new
      live "/stations/:id/edit", LibraryLive, :edit
      live "/discover", DiscoverLive, :index
    end
  end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:ham, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: HamWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end
end
