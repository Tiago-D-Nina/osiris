# Zernio

CRM de vendas conversacional multi-tenant. Base = **FlowCRM**; camada de mensageria unificada = **Zernio API** (zernio.com), que substitui Evolution API + WhatsApp Cloud API oficial + integração Meta.

> Codinome do repositório: `osiris`. Codinome do produto: `Zernio`.

## Arquitetura & plano

Documentos de referência em [`docs/`](./docs):

- [`ZERNIO_CONVERGENCE_MAP.md`](./docs/ZERNIO_CONVERGENCE_MAP.md) — blueprint de arquitetura (decisões, §0.0 transporte Zernio, riscos).
- [`ZERNIO_BUILD_PLAN.md`](./docs/ZERNIO_BUILD_PLAN.md) — plano de build: árvore de módulos, matriz de match das plataformas, plano de dados (§4), backlog por fase (§5).

## Backend

**Supabase standalone** (PostgreSQL + Auth + RLS + Edge Functions). Sem Lovable Cloud.

### Migrations (`supabase/migrations/`)

| Arquivo | Fase | O que faz |
|---|---|---|
| `00000000000000_initial_schema.sql` | base | Schema-base do FlowCRM (org/RBAC, CRM core, pipeline, whatsapp_ai_config, automações, email). Multi-tenant por `org_id`; RLS via `user_belongs_to_org`/`has_role`. |
| `20260701000001_zernio_transport.sql` | F0-E3 | `provider_type` aceita `'zernio'` (default) + tabela `zernio_connections`. |
| `20260701000002_onboarding_invite.sql` | F0-E4 | `handle_new_user` sem auto-org; onboarding por convite (multi-tenant real). |
| `20260701000010_catalog.sql` | F1-E1 | Catálogo + busca híbrida (pgvector HNSW + pg_trgm + tsvector pt-BR + RRF). |
| `20260701000011_quotes.sql` | F1-E2 | Orçamentos (HITL) + `org_commercial_settings` + numeração per-org. |
| `20260701000012_kanban_autopilot.sql` | F1-E4 | `deals.quote_id` + trigger `tg_quote_to_deal_stage` (orçamento → Kanban). |
| `20260701000013_inbound_queues.sql` | F1-E3 | Filas de processamento inbound do agente SDR (claim atômico por org). |

### Deploy (a fazer quando o Supabase estiver configurado)

```bash
# 1. criar projeto no Supabase e pegar o project ref
# 2. supabase link --project-ref <ref>
# 3. supabase db push        # aplica as migrations em ordem
```

Secrets necessários nas Edge Functions (fases seguintes): `ENCRYPTION_KEY` (32 bytes, AES-GCM), `ZERNIO_API_KEY` por org (cifrado), provider de IA (Gemini/OpenAI).

## Status

Em construção — **Fase 0/1** (fundação + agente SDR + catálogo/orçamento + Kanban automático). Ver backlog em `docs/ZERNIO_BUILD_PLAN.md §5`.
