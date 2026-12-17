defmodule Ham.Radio.Directory do
  @moduledoc """
  Client for the open [Radio Browser](https://www.radio-browser.info) directory.

  Mirrors are tried one after another with short timeouts; the last mirror
  that answered is tried first next time. Successful responses are cached
  briefly in `Ham.Radio.Cache`.
  """

  alias Ham.Radio.Broadcast
  alias Ham.Radio.Cache
  alias Ham.Radio.Sanitize

  @page_size 30
  @search_ttl :timer.minutes(5)
  @countries_ttl :timer.hours(6)
  @orders [
    {"votes", "Most loved"},
    {"clickcount", "Most heard"},
    {"clicktrend", "Rising"},
    {"bitrate", "Finest sound"}
  ]
  @order_values Enum.map(@orders, &elem(&1, 0))

  def page_size, do: @page_size

  @doc "The orderings offered on the world dial, as `{value, label}`."
  def orders, do: @orders

  @doc "Returns `order` if allowed, otherwise the default."
  def normalize_order(order) when order in @order_values, do: order
  def normalize_order(_), do: "votes"

  @doc """
  Searches the directory. `filters` is a map with optional `:query`,
  `:country` (ISO code), `:tag`, `:order` and `:offset`.

  Returns `{:ok, [Broadcast.t()]}` or `{:error, reason}`.
  """
  def search(filters) do
    params =
      [
        name: Sanitize.text(filters[:query], 80),
        countrycode: Sanitize.code(filters[:country], 2),
        tag: filters[:tag] |> Sanitize.text(40) |> then(&(&1 && String.downcase(&1))),
        order: normalize_order(filters[:order]),
        reverse: true,
        hidebroken: true,
        limit: @page_size,
        offset: Sanitize.count(filters[:offset])
      ]
      |> Enum.reject(fn {_k, v} -> is_nil(v) end)

    Cache.fetch({:search, params}, @search_ttl, fn ->
      with {:ok, body} <- get_json("/json/stations/search", params) do
        stations =
          body
          |> Enum.map(&Broadcast.from_directory/1)
          |> Enum.reject(&is_nil/1)
          |> Enum.uniq_by(&Broadcast.key/1)

        {:ok, stations}
      end
    end)
  end

  @doc """
  Countries with stations, most stations first, as
  `%{code: "CN", name: "China", count: 812}`.
  """
  def countries do
    Cache.fetch(:countries, @countries_ttl, fn ->
      with {:ok, body} <- get_json("/json/countries", order: "stationcount", reverse: true) do
        countries =
          body
          |> Enum.map(fn row ->
            code = Sanitize.code(row["iso_3166_1"], 2)

            %{
              code: code,
              name: Sanitize.text(row["name"], 60) || code,
              count: Sanitize.count(row["stationcount"])
            }
          end)
          |> Enum.filter(&(is_binary(&1.code) and String.length(&1.code) == 2 and &1.count >= 20))
          |> Enum.uniq_by(& &1.code)

        {:ok, countries}
      end
    end)
  end

  @doc """
  Fetches the default world-dial page and the country list in the
  background, so the first visit doesn't wait on the network.
  """
  def warm do
    _ = search(%{})
    _ = countries()
    :ok
  end

  ## Transport
  #
  # Mirrors differ a lot in speed and some are down at any given time, so
  # requests are *hedged*: ask the best-known mirror first; if it hasn't
  # answered within `@hedge_ms` (or fails), ask the next one as well. The
  # first good answer wins and the stragglers are killed.

  @hedge_ms 1_200
  @overall_ms 12_000

  defp get_json(path, params) do
    deadline = System.monotonic_time(:millisecond) + @overall_ms
    race(ordered_mirrors(), %{}, {path, params}, deadline, {:error, :no_mirrors})
  end

  defp race(waiting, running, request, deadline, last_error) do
    {running, waiting} = start_next(waiting, running, request)
    left = deadline - System.monotonic_time(:millisecond)

    cond do
      running == %{} ->
        last_error

      left <= 0 ->
        stop_all(running)
        {:error, :timeout}

      true ->
        wait = if waiting == [], do: left, else: min(hedge_ms(), left)

        receive do
          {ref, {mirror, {:ok, body}}} when is_map_key(running, ref) ->
            Process.demonitor(ref, [:flush])
            running |> Map.delete(ref) |> stop_all()
            Cache.put(:preferred_mirror, mirror, :timer.hours(1))
            {:ok, body}

          {ref, {_mirror, {:error, _} = error}} when is_map_key(running, ref) ->
            Process.demonitor(ref, [:flush])
            race(waiting, Map.delete(running, ref), request, deadline, error)

          {:DOWN, ref, :process, _pid, reason} when is_map_key(running, ref) ->
            race(waiting, Map.delete(running, ref), request, deadline, {:error, reason})
        after
          # Nobody answered in time: keep waiting on the running requests
          # and hedge with the next mirror (each pass of race/5 starts one).
          wait -> race(waiting, running, request, deadline, last_error)
        end
    end
  end

  defp start_next([], running, _request), do: {running, []}

  defp start_next([mirror | rest], running, {path, params}) do
    task =
      Task.Supervisor.async_nolink(Ham.TaskSupervisor, fn ->
        {mirror, request(mirror, path, params)}
      end)

    {Map.put(running, task.ref, task), rest}
  end

  defp stop_all(running),
    do: Enum.each(running, fn {_ref, task} -> Task.shutdown(task, :brutal_kill) end)

  defp hedge_ms, do: Application.get_env(:ham, :radio_browser_hedge_ms, @hedge_ms)

  defp request(mirror, path, params) do
    opts =
      [
        base_url: mirror,
        url: path,
        params: params,
        headers: [{"user-agent", "Ham/1.0 (personal radio)"}],
        connect_options: [timeout: 3_000],
        receive_timeout: 8_000,
        retry: false
      ]
      |> Keyword.merge(Application.get_env(:ham, :radio_browser_req, []))

    case Req.get(opts) do
      {:ok, %Req.Response{status: 200, body: body}} when is_list(body) -> {:ok, body}
      {:ok, %Req.Response{status: status}} -> {:error, {:http_status, status}}
      {:error, exception} -> {:error, exception}
    end
  end

  defp ordered_mirrors do
    mirrors = Application.fetch_env!(:ham, :radio_browser_mirrors)

    case Cache.get(:preferred_mirror) do
      {:ok, preferred} ->
        if preferred in mirrors, do: [preferred | mirrors -- [preferred]], else: mirrors

      :miss ->
        mirrors
    end
  end
end
