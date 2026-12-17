defmodule Ham.Radio.DirectoryTest do
  use ExUnit.Case, async: true

  import Ham.RadioFixtures

  alias Ham.Radio.Directory

  test "search/1 sends the filters and returns clean broadcasts" do
    test_pid = self()

    Req.Test.stub(Directory, fn conn ->
      send(test_pid, {:params, URI.decode_query(conn.query_string)})
      Req.Test.json(conn, [directory_entry(%{}), %{"name" => "broken"}])
    end)

    assert {:ok, [station]} =
             Directory.search(%{query: " tea ", country: "cn", tag: "Guzheng", order: "bogus"})

    assert station.country_code == "CN"
    assert_received {:params, params}

    assert %{"name" => "tea", "countrycode" => "CN", "tag" => "guzheng", "order" => "votes"} =
             params

    assert %{"hidebroken" => "true", "limit" => "30", "offset" => "0"} = params
  end

  test "search/1 leaves out empty filters" do
    test_pid = self()

    Req.Test.stub(Directory, fn conn ->
      send(test_pid, {:params, URI.decode_query(conn.query_string)})
      Req.Test.json(conn, [])
    end)

    assert {:ok, []} = Directory.search(%{query: "", country: nil})
    assert_received {:params, params}
    refute Map.has_key?(params, "name")
    refute Map.has_key?(params, "countrycode")
  end

  test "falls over to the next mirror" do
    Req.Test.stub(Directory, fn
      %{host: "mirror-a.test"} = conn -> Plug.Conn.send_resp(conn, 503, "busy")
      conn -> Req.Test.json(conn, [directory_entry(%{})])
    end)

    assert {:ok, [_]} = Directory.search(%{})
  end

  test "hedges: a slow mirror doesn't hold up a quick one" do
    Req.Test.stub(Directory, fn
      %{host: "mirror-a.test"} = conn ->
        # Far slower than the 50ms hedge delay configured for tests.
        receive do
        after
          2_000 -> Req.Test.json(conn, [])
        end

      conn ->
        Req.Test.json(conn, [directory_entry(%{"name" => "Quick"})])
    end)

    {micros, result} = :timer.tc(fn -> Directory.search(%{}) end)
    assert {:ok, [%{name: "Quick"}]} = result
    assert micros < 1_000_000
  end

  test "returns an error when every mirror fails" do
    Req.Test.stub(Directory, &Req.Test.transport_error(&1, :econnrefused))
    assert {:error, %Req.TransportError{reason: :econnrefused}} = Directory.search(%{})
  end

  test "countries/0 keeps real countries with enough stations" do
    Req.Test.stub(Directory, fn conn ->
      Req.Test.json(conn, [
        %{"iso_3166_1" => "CN", "name" => "China", "stationcount" => 812},
        %{"iso_3166_1" => "", "name" => "Nowhere", "stationcount" => 900},
        %{"iso_3166_1" => "VA", "name" => "Vatican", "stationcount" => 3}
      ])
    end)

    assert {:ok, [%{code: "CN", name: "China", count: 812}]} = Directory.countries()
  end
end
