defmodule Beevo.SitesController do
  @moduledoc """
  The part of the Sites API our projects use to register themselves:

    * `GET /api/v1/sites/:site_id`
    * `POST /api/v1/sites`
    * `PUT /api/v1/sites/goals`

  Upstream only ships the Sites API with Enterprise Edition since v2.1.
  """
  use PlausibleWeb, :controller

  alias Plausible.{Goals, Repo, Site, Sites, Teams}
  alias PlausibleWeb.Api.Helpers, as: H

  def get(conn, %{"site_id" => domain}) do
    case find_site(conn, domain) do
      nil -> H.not_found(conn, "Site could not be found")
      site -> json(conn, site)
    end
  end

  def create(conn, params) do
    params = Map.take(params, ["domain", "timezone"])

    case Sites.create(conn.assigns.current_user, params, conn.assigns.current_team) do
      {:ok, %{site: site}} ->
        json(conn, site)

      {:error, _step, %Ecto.Changeset{} = changeset, _changes} ->
        H.bad_request(conn, error_message(changeset))

      {:error, _step, reason, _changes} ->
        H.bad_request(conn, "Site could not be created: #{inspect(reason)}")
    end
  end

  def create_goal(conn, params) do
    with {:ok, domain} <- fetch_param(params, "site_id"),
         {:ok, type} when type in ["event", "page"] <- fetch_param(params, "goal_type"),
         %Site{} = site <- find_site(conn, domain),
         goal_params = Map.take(params, ["goal_type", "event_name", "page_path", "display_name"]),
         {:ok, goal} <- Goals.find_or_create(site, goal_params) do
      json(conn, goal)
    else
      nil ->
        H.not_found(conn, "Site could not be found")

      {:missing, param} ->
        H.bad_request(conn, "Parameter `#{param}` is required to create a goal")

      {:ok, _type} ->
        H.bad_request(conn, "Parameter `goal_type` must be `event` or `page`")

      {:error, %Ecto.Changeset{} = changeset} ->
        H.bad_request(conn, error_message(changeset))

      {:error, reason} ->
        H.bad_request(conn, "Goal could not be created: #{inspect(reason)}")
    end
  end

  defp fetch_param(params, key) do
    case params do
      %{^key => value} when is_binary(value) -> {:ok, value}
      _ -> {:missing, key}
    end
  end

  defp find_site(conn, domain) do
    %{current_user: user, current_team: team} = conn.assigns
    site = Repo.get_by(Site, domain: domain)

    if site && (is_nil(team) or team.id == site.team_id) &&
         Teams.Memberships.has_editor_access?(site, user),
       do: site
  end

  defp error_message(changeset) do
    {field, {message, _opts}} = List.first(changeset.errors)
    "#{field}: #{message}"
  end
end
