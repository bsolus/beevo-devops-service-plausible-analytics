defmodule Beevo.AuthorizeSitesAPI do
  @moduledoc """
  Authorizes requests to `Beevo.SitesController`.

  Accepts API keys with the `sites:provision:*` scope, as before the update to
  Plausible v3. Upstream's `AuthorizePublicAPI` can't be used here because it
  requires a plan with the Sites API, which Community Edition doesn't have.
  """

  @behaviour Plug

  import Plug.Conn

  alias Plausible.{Auth, RateLimit}
  alias PlausibleWeb.Api.Helpers, as: H

  @scope "sites:provision:*"

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    with {:ok, token} <- get_bearer_token(conn),
         {:ok, %{api_key: api_key, team: team}} <- Auth.find_api_key(token),
         true <- @scope in api_key.scopes,
         {:allow, _} <- check_rate_limit(api_key) do
      conn
      |> assign(:current_user, api_key.user)
      |> assign(:current_team, team)
    else
      {:error, :missing_api_key} ->
        H.unauthorized(
          conn,
          "Missing API key. Please use a valid Plausible API key as a Bearer Token."
        )

      {:deny, limit} ->
        H.too_many_requests(
          conn,
          "Too many API requests. Your API key is limited to #{limit} requests per hour."
        )

      _ ->
        H.unauthorized(
          conn,
          "Invalid API key. Please make sure you're using a valid API key with access to the resource you've requested."
        )
    end
  end

  defp get_bearer_token(conn) do
    case get_req_header(conn, "authorization") do
      ["Bearer " <> token | _] -> {:ok, String.trim(token)}
      _ -> {:error, :missing_api_key}
    end
  end

  defp check_rate_limit(api_key) do
    RateLimit.check_rate(
      "beevo_sites_api:#{api_key.id}",
      to_timeout(hour: 1),
      Auth.ApiKey.hourly_request_limit()
    )
  end
end
