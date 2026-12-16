defmodule Beevo.Routes do
  @moduledoc """
  Beevo's own routes, plugged into `PlausibleWeb.Router` with a single
  `use Beevo.Routes` line so that upstream updates rarely conflict with them.

  `/api/v1/full/stats/*` exposes the dashboard's internal stats endpoints to
  API key holders. `Beevo.FullStatsCompat` keeps the request and response
  format our clients were written against.

  `/api/v1/sites` lets our projects register themselves. Enterprise Edition
  builds have upstream's own version of it, so ours is left out there.
  """
  use Plausible

  defmacro __using__(_opts) do
    [full_stats_routes(), on_ce(do: sites_routes(), else: nil)]
  end

  defp full_stats_routes do
    quote do
      pipeline :beevo_full_stats do
        plug :accepts, ["json"]
        plug PlausibleWeb.Plugs.AuthorizePublicAPI
        plug Beevo.FullStatsCompat
      end

      scope "/api/v1/full/stats", PlausibleWeb.Api,
        assigns: %{api_scope: "stats:read:*", api_context: :site} do
        pipe_through :beevo_full_stats

        get "/current-visitors", StatsController, :current_visitors
        get "/main-graph", StatsController, :main_graph
        get "/top-stats", StatsController, :top_stats
        get "/sources", StatsController, :sources
        get "/utm_mediums", StatsController, :utm_mediums
        get "/utm_sources", StatsController, :utm_sources
        get "/utm_campaigns", StatsController, :utm_campaigns
        get "/utm_contents", StatsController, :utm_contents
        get "/utm_terms", StatsController, :utm_terms
        get "/referrers/:referrer", StatsController, :referrer_drilldown
        get "/pages", StatsController, :pages
        get "/entry-pages", StatsController, :entry_pages
        get "/exit-pages", StatsController, :exit_pages
        get "/countries", StatsController, :countries
        get "/regions", StatsController, :regions
        get "/cities", StatsController, :cities
        get "/browsers", StatsController, :browsers
        get "/browser-versions", StatsController, :browser_versions
        get "/operating-systems", StatsController, :operating_systems
        get "/operating-system-versions", StatsController, :operating_system_versions
        get "/screen-sizes", StatsController, :screen_sizes
        get "/conversions", StatsController, :conversions
        get "/property/:prop_key", StatsController, :custom_prop_values
        get "/suggestions/:filter_name", StatsController, :filter_suggestions
      end
    end
  end

  on_ce do
    defp sites_routes do
      quote do
        pipeline :beevo_sites do
          plug :accepts, ["json"]
          plug Beevo.AuthorizeSitesAPI
        end

        scope "/api/v1/sites", Beevo do
          pipe_through :beevo_sites

          post "/", SitesController, :create
          put "/goals", SitesController, :create_goal
          get "/:site_id", SitesController, :get
        end
      end
    end
  end
end
