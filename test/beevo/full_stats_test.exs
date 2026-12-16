defmodule Beevo.FullStatsTest do
  @moduledoc """
  The contract our clients (beevo-cms-app-analytics, beevo-saas-plugin-extends)
  rely on. A failure after an upstream update means it would break them.
  """
  use PlausibleWeb.ConnCase

  @endpoints ~w(current-visitors main-graph top-stats sources utm_mediums utm_sources
                utm_campaigns utm_contents utm_terms referrers/Bing pages entry-pages
                exit-pages countries regions cities browsers browser-versions
                operating-systems operating-system-versions screen-sizes conversions
                property/step suggestions/page)

  @custom_range %{
    "period" => "custom",
    "from" => "2021-01-01",
    "to" => "2021-01-02",
    "with_imported" => "true",
    "filters" => ""
  }

  setup [:create_user, :create_site, :create_api_key, :use_api_key]

  setup %{site: site} do
    populate_stats(site, [
      build(:pageview,
        user_id: 1,
        pathname: "/landing",
        country_code: "PT",
        screen_size: "Mobile",
        referrer_source: "Google",
        timestamp: ~N[2021-01-01 10:00:00]
      ),
      build(:pageview, user_id: 1, pathname: "/exit", timestamp: ~N[2021-01-01 10:05:00]),
      build(:pageview, user_id: 2, pathname: "/landing", timestamp: ~N[2021-01-01 11:00:00]),
      build(:event,
        user_id: 1,
        name: "checkout_page",
        pathname: "/landing",
        "meta.key": ["step"],
        "meta.value": ["payment"],
        timestamp: ~N[2021-01-01 10:06:00]
      ),
      build(:event,
        user_id: 3,
        name: "other",
        pathname: "/landing",
        "meta.key": ["step"],
        "meta.value": ["ignored"],
        timestamp: ~N[2021-01-01 12:00:00]
      )
    ])

    insert(:goal, site: site, event_name: "checkout_page")
    :ok
  end

  defp stats(conn, site, endpoint, params \\ %{}) do
    params = @custom_range |> Map.merge(params) |> Map.put("site_id", site.domain)
    conn |> get("/api/v1/full/stats/#{endpoint}", params) |> json_response(200)
  end

  test "every endpoint responds", %{conn: conn, site: site} do
    for endpoint <- @endpoints, do: stats(conn, site, endpoint)
  end

  test "requires a valid API key and a site the key has access to", %{conn: conn, site: site} do
    url = "/api/v1/full/stats/countries"

    assert build_conn() |> get(url, %{"site_id" => site.domain}) |> json_response(401)
    assert conn |> get(url, %{"site_id" => new_site().domain}) |> json_response(401)
    assert conn |> get(url) |> json_response(400)
  end

  test "breakdowns are plain lists", %{conn: conn, site: site} do
    assert [%{"name" => "Portugal", "code" => "PT", "alpha_3" => "PRT", "visitors" => 1} = row] =
             stats(conn, site, "countries")

    assert is_number(row["percentage"])

    assert %{"name" => "Mobile", "visitors" => 1} =
             conn |> stats(site, "screen-sizes") |> Enum.find(&(&1["name"] == "Mobile"))

    assert %{"name" => "Google", "visitors" => 1} =
             conn |> stats(site, "sources") |> Enum.find(&(&1["name"] == "Google"))

    assert [] = stats(conn, site, "utm_mediums")
    assert %{"referrers" => []} = stats(conn, site, "referrers/Bing")
  end

  test "renamed keys are still available", %{conn: conn, site: site} do
    assert %{"unique_entrances" => 2, "total_entrances" => 2} =
             conn |> stats(site, "entry-pages") |> Enum.find(&(&1["name"] == "/landing"))

    assert %{"unique_exits" => 1, "total_exits" => 1} =
             conn |> stats(site, "exit-pages") |> Enum.find(&(&1["name"] == "/exit"))

    assert [%{"name" => "checkout_page", "unique_conversions" => 1, "total_conversions" => 1}] =
             stats(conn, site, "conversions", %{"filters" => "[]"})
  end

  test "conversions are not truncated by limit", %{conn: conn, site: site} do
    insert(:goal, site: site, event_name: "other")
    assert [_, _] = stats(conn, site, "conversions", %{"limit" => "1"})
  end

  test "filters given as a JSON object are applied", %{conn: conn, site: site} do
    assert [%{"name" => "payment", "unique_conversions" => 1, "total_conversions" => 1}] =
             stats(conn, site, "property/step", %{"filters" => ~s({"goal":"checkout_page"})})

    for {filters, pages} <- [
          {%{"page" => "/exit"}, ["/exit"]},
          {%{"page" => "!/exit"}, ["/landing"]},
          {%{"page" => "/ex*"}, ["/exit"]},
          {%{"page" => "!/ex*"}, ["/landing"]},
          {%{"page" => "~land"}, ["/landing"]},
          {%{"country" => "PT"}, ["/exit", "/landing"]}
        ] do
      rows = stats(conn, site, "pages", %{"filters" => JSON.encode!(filters)})
      assert {filters, rows |> Enum.map(& &1["name"]) |> Enum.sort()} == {filters, pages}
    end
  end

  test "hourly graph", %{conn: conn, site: site} do
    assert %{"labels" => labels, "plot" => plot} =
             stats(conn, site, "main-graph", %{
               "period" => "day",
               "date" => "2021-01-01",
               "interval" => "hour",
               "metric" => "visitors",
               "filters" => "[]"
             })

    assert length(labels) == 24
    assert Enum.at(labels, 10) == "2021-01-01 10:00:00"
    assert Enum.slice(plot, 9..12) == [0, 1, 1, 1]
  end

  # The requests made by PlausibleIntegration.php through CrmReportsService.php
  describe "store reports" do
    test "conversions of a single goal", %{conn: conn, site: site} do
      insert(:goal, site: site, event_name: "other")

      for {goal, rate} <- [{"checkout_page", 33.33}, {"other", 33.33}] do
        assert [%{"name" => ^goal, "conversion_rate" => actual} | _] =
                 stats(conn, site, "conversions", %{
                   "filters" => JSON.encode!(%{"goal" => goal}),
                   "limit" => "1"
                 })

        assert_in_delta actual, rate, 0.1
      end
    end

    test "hourly conversions filtered by goal and campaign", %{conn: conn, site: site} do
      # "Direct / None" means "no campaign", so only this conversion counts
      populate_stats(site, [
        build(:event,
          user_id: 4,
          name: "checkout_page",
          pathname: "/landing",
          utm_campaign: "promo",
          timestamp: ~N[2021-01-01 15:00:00]
        )
      ])

      assert %{"labels" => labels, "plot" => plot} =
               stats(conn, site, "main-graph", %{
                 "period" => "day",
                 "date" => "2021-01-01",
                 "interval" => "hour",
                 "metric" => "conversions",
                 "filters" => ~s({"goal":"checkout_page","utm_campaign":"!Direct / None"})
               })

      assert length(labels) == 24
      assert Enum.at(plot, 15) == 1
      assert Enum.sum(plot) == 1
    end

    test "public stats API", %{conn: conn, site: site} do
      # "Direct / None" means "no campaign", so only this conversion counts
      populate_stats(site, [
        build(:event,
          user_id: 4,
          name: "checkout_page",
          pathname: "/landing",
          utm_campaign: "promo",
          timestamp: ~N[2021-01-01 15:00:00]
        )
      ])

      params = %{
        "site_id" => site.domain,
        "period" => "custom",
        "date" => "2021-01-01,2021-01-02",
        "metrics" => "visitors,pageviews,bounce_rate,visit_duration,visits",
        "compare" => "",
        "filters" => ""
      }

      assert %{"results" => %{"visitors" => %{"value" => 4}}} =
               conn |> get("/api/v1/stats/aggregate", params) |> json_response(200)

      assert %{"results" => [%{"date" => "2021-01-01", "visitors" => 4}, _]} =
               conn |> get("/api/v1/stats/timeseries", params) |> json_response(200)

      params = %{
        params
        | "metrics" => "visitors,pageviews",
          "filters" => "event:name==checkout_page;visit:utm_campaign!=Direct / None"
      }

      assert %{"results" => [%{"date" => "2021-01-01", "visitors" => 1}, _]} =
               conn |> get("/api/v1/stats/timeseries", params) |> json_response(200)
    end
  end

  test "interval=date is accepted", %{conn: conn, site: site} do
    assert %{"labels" => ["2021-01-01", "2021-01-02"]} =
             stats(conn, site, "main-graph", %{"interval" => "date"})
  end

  test "top stats include the change from the previous period", %{conn: conn, site: site} do
    assert %{"top_stats" => [%{"name" => "Unique visitors", "value" => 3, "change" => _} | _]} =
             stats(conn, site, "top-stats")
  end

  test "errors are passed through", %{conn: conn, site: site} do
    params = %{"site_id" => site.domain, "period" => "day", "date" => "nope"}

    assert %{"error" => _} =
             conn |> get("/api/v1/full/stats/countries", params) |> json_response(400)
  end
end
