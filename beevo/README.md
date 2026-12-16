# Fork do Plausible da Beevo

Community Edition (AGPL) mais as alterações abaixo. A versão de base está em
[`UPSTREAM_VERSION`](UPSTREAM_VERSION).

## O que alterámos

| Onde | O quê |
| --- | --- |
| `lib/beevo/routes.ex` | Rotas `/api/v1/full/stats/*`: endpoints do dashboard acessíveis com API key |
| `lib/beevo/full_stats_compat.ex` | Mantém o formato antigo de pedidos e respostas nessas rotas |
| `lib/beevo/sites_controller.ex`, `authorize_sites_api.ex` | Registo de projetos por API: consultar site, criar site, criar goals |
| `lib/plausible_web/router.ex` | Uma linha: `use Beevo.Routes` |
| `tracker/src/track.js` | Não regista eventos quando o `localStorage` está inacessível |
| `test/beevo/` | Testes do contrato usado pelos nossos projetos |

Código novo vai para `lib/beevo/`. Em ficheiros do Plausible, só a linha que o liga.

## Atualizar para uma nova versão

```bash
git switch master && git pull
beevo/update-upstream.sh          # ou: beevo/update-upstream.sh v3.3.0
```

O script cria o branch `update/plausible-<versão>` com a nova versão e as nossas
alterações por cima. Só há conflitos em ficheiros que alterámos (hoje, o router e o
`track.js`). Depois:

1. Ler as [release notes](https://github.com/plausible/analytics/releases).
2. Correr `MIX_ENV=ce_test mix test test/beevo` (precisa de Postgres e ClickHouse;
   versões em `.github/workflows/elixir.yml`). Uma falha significa que os nossos
   clientes iam partir.
3. Abrir PR e fazer **merge commit**. Com squash perde-se a ligação ao histórico do
   Plausible (o script continua a funcionar).

Não fazer push das tags `v*` do Plausible para este repositório: disparam o workflow
que publica as imagens deles.

## Imagem e ambiente de testes

O workflow `.github/workflows/beevo-image.yml` constrói a imagem em cada push para
`master` ou `update/**` e publica-a com uma tag fixa, `<versão>-<commit>`:

    ghcr.io/bsolus/beevo-devops-service-plausible-analytics:v3.2.2-abc1234

Para instalar ou atualizar https://analytics-beta.beevo.com (namespace `plausible-beta`)
com a imagem do commit atual, ou com a tag indicada:

```bash
KUBECONFIG=~/.kube/beevo-workloads.yaml beevo/k8s/deploy-beta.sh [tag]
```

Na primeira instalação, indicar também quem pode aceder, por exemplo
`ALLOW_IPS=203.0.113.4/32`. O beta tem uma cópia dos dados de produção: só aceita esses
IPs e não consegue enviar emails.

A imagem é pública, como o repositório: não é preciso nenhum secret para a descarregar.

## Passar a produção da versão de 2023 para a v3.2.2

A base anterior era um commit de março de 2023, entre a v1.5.1 e a v2.0.0. **Não saltar
diretamente para a v3.2.2**: os eventos mudaram para as tabelas `events_v2` e
`sessions_v2`, e os dados antigos só são copiados por uma migração manual da v2.0.0.

Ensaiado em dezembro de 2026 com uma cópia da produção (194 milhões de eventos, 128
sites). Visitantes, pageviews, rejeição, duração e conversões ficaram iguais nos sites e
meses comparados; as visitas variam cerca de 1%, porque a v3 as conta de outra forma.

1. Backup dos volumes do Postgres e do ClickHouse. Espaço livre: pelo menos 2x o do
   ClickHouse (no ensaio, 8,4 GB passaram a 16 GB, por ficarem as tabelas antigas).
2. `plausible/analytics:v2.0.0` com ClickHouse `23.3.7.5-alpine`. Com a app a correr,
   copiar o histórico (7 minutos no ensaio) e confirmar que `events` e `events_v2` têm o
   mesmo número de linhas antes de avançar:

   ```bash
   bin/plausible rpc 'Plausible.DataMigration.NumericIDs.run(interactive?: false)'
   ```

3. `ghcr.io/plausible/community-edition:v2.1.5` com ClickHouse `24.3.3.102-alpine`.
   Retirar `db init-admin` do comando de arranque e definir `TOTP_VAULT_KEY`
   (`openssl rand -base64 32`).
4. `v3.0.1` com ClickHouse `24.12-alpine` e `CLICKHOUSE_SKIP_USER_SETUP=1`.
5. A nossa imagem v3.2.2 com ClickHouse `25.11.5.8-alpine`.

Manter o `SECRET_KEY_BASE` atual: sem ele, as chaves de API das lojas deixam de funcionar.

Os goals de sites já apagados são removidos. No fim, podem apagar-se no ClickHouse as
tabelas `events`, `sessions` e `sessions_v2_tmp_versioned`, que já não são usadas.

Durante os passos 2 a 4, `/api/v1/full/stats` não existe (são imagens oficiais): os
relatórios das lojas falham até ao passo 5. A recolha de eventos funciona.

Construir a imagem com `docker build .`, **sem** `MIX_ENV=prod`. Isso geraria a edição
Enterprise, que não temos licença para usar e cujas migrações apagam as tabelas
`events` e `sessions` antigas.

Variáveis de ambiente que deixaram de existir: `DISABLE_AUTH`, `SITE_LIMIT`,
`SITE_LIMIT_EXEMPT`, `IP_BLOCKLIST`, `GOOGLE_MAX_BUFFER_SIZE`, `STORAGE_DIR`,
`DATABASE_NAME`. `MAILER_ADAPTER` passou a ser `Bamboo.Mua` por omissão.

## Breaking changes da v3 para os nossos projetos

### Registo de projetos (`/api/v1/sites`)

A API de sites passou a ser exclusiva da Enterprise. Repusemos só o que o `Preload.php`
do `beevo-cms-app-analytics` usa:

| Endpoint | Método em `PlausibleIntegration.php` |
| --- | --- |
| `GET /api/v1/sites/:domínio` | `getSites` |
| `POST /api/v1/sites` | `createSite` |
| `PUT /api/v1/sites/goals` | `registerGoals` |

Continuam sem existir: apagar sites e goals, e criar shared links por API.

É preciso uma chave com o scope `sites:provision:*`. As que existem continuam a servir,
mas o dashboard já não permite criar novas. Para criar uma (a chave só é mostrada aqui):

```bash
bin/plausible rpc 'alias Plausible.{Auth, Repo}; u = Repo.get_by!(Auth.User, email: "EMAIL"); {:ok, k} = %Auth.ApiKey{} |> Auth.ApiKey.changeset(nil, %{name: "beevo", user_id: u.id, scopes: ["sites:provision:*"]}) |> Repo.insert(); IO.puts(k.key)'
```

### Resolvidos pela camada de compatibilidade

| Mudança na v3 | Efeito sem a camada |
| --- | --- |
| Listas passaram a `{"results": [...]}` | `plausible.service.ts` mostraria gráficos vazios, sem erro |
| Filtros em objeto JSON são ignorados | Encomendas e checkout com números sem filtro, sem erro |
| `unique_entrances`, `total_entrances`, `unique_exits`, `total_exits`, `unique_conversions`, `total_conversions` mudaram de nome | Landing pages e conversões sem valores |
| `conversions` passou a respeitar `limit` | Menos goals do que antes |
| `interval=date` passou a `day` | Erro 400 |

### Diferenças que ficam

- `percentage` é agora sobre o total de visitantes, e não sobre a soma da lista.
- O gráfico do dia atual termina na hora atual, em vez de ir até às 24h.
- `top-stats`: "Visits" chama-se agora "Total visits".
- `referrers/:referrer` já não devolve `total_visitors`. `referrers/Google` sem Search
  Console configurado devolve erro 422.
- `7d`, `30d`, `6mo` e `12mo` já não incluem o dia ou mês atual. `custom` não muda.
- Propriedades (`props`) de eventos e goals têm de estar configurados no site para
  aparecerem no dashboard.

## Já há suporte oficial?

Para ler estatísticas, sim: `POST /api/v2/query` (existe na Community Edition) cobre
tudo o que os nossos projetos pedem a `/api/v1/full/stats`.

| Método em `PlausibleIntegration.php` | Dimensão na API v2 |
| --- | --- |
| `getStatsTimeseriesByHour` | `time:hour` |
| `getStatsCountries` | `visit:country`, `visit:country_name` |
| `getStatsDevices` | `visit:device` |
| `getStatsSources` | `visit:source` |
| `getStatsMedium` | `visit:utm_medium` |
| `getStatsLandingPage` | `visit:entry_page` |
| `getStatsGoals` | `event:goal` |
| `getStatsGoalProperty` | `event:props:<nome>` com filtro `event:goal` |

Com `beevo-cms-app-analytics` e `beevo-saas-plugin-extends` migrados para essa API,
as rotas `/api/v1/full/stats` e o `full_stats_compat.ex` podem ser apagados.

Sem equivalente oficial na Community Edition: criar sites por API (daí a nossa), e a alteração ao
tracker.
