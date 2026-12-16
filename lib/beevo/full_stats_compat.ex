defmodule Beevo.FullStatsCompat do
  @moduledoc """
  Keeps `/api/v1/full/stats/*` compatible with the contract it had before the
  update to Plausible v3, while still running upstream's `StatsController`.

  Requests:

    * `filters` given as a JSON object (`{"goal": "Signup"}`) are translated to
      the list format. Upstream silently ignores objects, which would return
      unfiltered numbers.
    * `interval=date` is translated to `interval=day`
    * `top-stats` compares with the previous period by default
    * `conversions` ignores `limit` and returns up to 100 goals
    * `q` is optional in `suggestions`

  Responses:

    * breakdowns are returned as a plain list instead of `{"results": [...]}`
    * renamed keys are also returned under their former name
  """

  @behaviour Plug

  @event_filters ["name", "page"]

  @former_keys %{
    entry_pages: %{"visitors" => "unique_entrances", "visits" => "total_entrances"},
    exit_pages: %{"visitors" => "unique_exits", "visits" => "total_exits"},
    conversions: %{"visitors" => "unique_conversions", "events" => "total_conversions"},
    custom_prop_values: %{"visitors" => "unique_conversions", "events" => "total_conversions"}
  }

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    endpoint = Enum.at(conn.path_info, 4)

    %{conn | params: conn.params |> convert_params() |> put_defaults(endpoint)}
    |> Plug.Conn.register_before_send(&convert_response/1)
  end

  defp convert_params(params) do
    params
    |> Map.replace_lazy("filters", &convert_filters/1)
    |> Map.replace_lazy("interval", fn
      "date" -> "day"
      interval -> interval
    end)
  end

  defp put_defaults(params, "top-stats"),
    do: Map.put_new(params, "comparison", "previous_period")

  defp put_defaults(params, "conversions"), do: Map.put(params, "limit", "100")
  defp put_defaults(params, "suggestions"), do: Map.put_new(params, "q", "")
  defp put_defaults(params, _endpoint), do: params

  defp convert_filters(filters) when is_binary(filters) do
    case JSON.decode(filters) do
      {:ok, %{} = legacy} -> legacy |> Enum.flat_map(&convert_filter/1) |> JSON.encode!()
      _ -> filters
    end
  end

  defp convert_filters(filters), do: filters

  defp convert_filter({"props", props}) when is_map(props) do
    Enum.map(props, fn {key, value} -> build_filter("event:props:" <> key, value) end)
  end

  defp convert_filter({"goal", goal}), do: [["is", "event:goal", [goal]]]

  defp convert_filter({name, value}) when name in @event_filters,
    do: [build_filter("event:" <> name, value)]

  defp convert_filter({name, value}), do: [build_filter("visit:" <> name, value)]

  defp build_filter(dimension, "~" <> value), do: ["contains", dimension, [value]]

  defp build_filter(dimension, "!" <> value) do
    if wildcard?(dimension, value),
      do: ["matches_wildcard_not", dimension, [value]],
      else: ["is_not", dimension, [value]]
  end

  defp build_filter(dimension, value) do
    if wildcard?(dimension, value),
      do: ["matches_wildcard", dimension, [value]],
      else: ["is", dimension, [value]]
  end

  defp wildcard?(dimension, value),
    do: String.contains?(dimension, "page") and String.contains?(value, "*")

  defp convert_response(%Plug.Conn{status: 200} = conn) do
    action = conn.private[:phoenix_action]

    with true <- json?(conn),
         {:ok, %{"results" => results}} when is_list(results) <-
           conn.resp_body |> IO.iodata_to_binary() |> JSON.decode() do
      rows = Enum.map(results, &add_former_keys(&1, Map.get(@former_keys, action, %{})))
      body = if action == :referrer_drilldown, do: %{"referrers" => rows}, else: rows

      %{conn | resp_body: JSON.encode_to_iodata!(body)}
    else
      _ -> conn
    end
  end

  defp convert_response(conn), do: conn

  defp json?(conn) do
    conn
    |> Plug.Conn.get_resp_header("content-type")
    |> Enum.any?(&String.starts_with?(&1, "application/json"))
  end

  defp add_former_keys(row, former_keys) do
    for {key, former_key} <- former_keys, Map.has_key?(row, key), into: row do
      {former_key, row[key]}
    end
  end
end
