defmodule HamWeb.PageController do
  use HamWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
