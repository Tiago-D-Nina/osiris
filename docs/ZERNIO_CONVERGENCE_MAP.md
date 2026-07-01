# Zernio — Blueprint de Convergência

> **Produto unificado:** Zernio (codinome). **Espinha dorsal:** FlowCRM (`/home/taeronin/projects/vinland/Osiris/flowcrm-remix-20-04`).
> **Documento de arquitetura-chefe.** Consolida 5 mapeamentos (Pilar A — FlowCRM como base; Pilar B — Agente SDR + Kanban; Pilar C — Disparo oficial Meta + templates; Garimpo 1 — vendas/WhatsApp/analytics; Garimpo 2 — domínios isolados) e as análises dos 10 projetos do portfólio Viver de IA.
> **Estado real do FlowCRM (não o do README):** 64 edge functions, 52 migrations (~104 tabelas), 47 páginas, ~46 tabelas com `org_id`, RBAC `owner/admin/member`, RLS por `org_id` em tudo, **1 teste trivial** (`src/test/example.test.ts`).
> Onde os 5 documentos discordavam, este blueprint **decide** (não apresenta as duas opções). As quatro decisões de convergência estão marcadas com **[RESOLVIDO]** ao longo do texto.

---

## 0.0 — Zernio DEFINIDO (atualização 2026-06-30) — **SUPERSEDE §0.1**

**Zernio (zernio.com) NÃO é "marca" nem hipótese: é uma API REST unificada de mensageria/social** para devs e agentes de IA que **substitui Evolution API + WhatsApp Cloud API oficial + integração Meta** por uma única camada. Fatos técnicos confirmados (docs):

- **Base URL** `https://zernio.com/api/v1`; **auth** `Authorization: Bearer sk_<64 hex>` (chave única por conta).
- **Conexão de número:** Embedded Signup de **1 clique** / OAuth (`getConnectUrl()`) — **sem Meta developer app nem Business Manager**; opção headless (`POST /connect/connect-whatsapp-credentials`).
- **37 endpoints WhatsApp** (messaging, broadcasts, templates CRUD, contacts/CRM, phone numbers, business profile). Ex.: `POST /broadcasts/create-broadcast` (100 destinatários/req, variáveis por usuário), `GET /whatsapp/get-whatsapp-templates`, `GET /messages/list-inbox-conversations`, `GET /whatsapp-flows/list-whatsapp-flows`, `GET /whatsapp/list-whatsapp-group-chats`.
- **Tipos de msg:** text/template/image/video/document/audio; template exigido fora da janela de 24h (regra Meta).
- **Webhooks** para inbound + status + read (um único webhook, todos os canais). Esquema de assinatura/HMAC **a confirmar na doc**.
- **15+ canais** (WhatsApp, Instagram, Facebook/Messenger, Telegram, TikTok, X, LinkedIn, YouTube, Threads, etc.) + 6 redes de anúncios; **MCP server** expondo as mesmas capacidades como ferramentas.
- **Preço:** usage-based por conta conectada; repassa a conversa Meta com markup ~zero; free tier.

**Consequência para a decisão-mãe:** cai a hipótese "(a) só marca". Zernio é a **camada de transporte canônica** — `ZernioTransport` **deixa de ser stub e vira o provider PRIMÁRIO**. Evolution e Meta Cloud direto viram **legado de migração** (mantidos só na transição, depois removíveis). A abstração `_shared/transport.ts` (§2.4) **continua válida** — era exatamente o encaixe previsto.

**Deltas por seção (este override vence onde houver conflito):**
- **§2.4 Transporte:** `whatsapp_instances.provider_type` **default = `'zernio'`**. `ZernioTransport` = primário (implementa `send`/`getStatus` contra `https://zernio.com/api/v1`, Bearer `sk_`). `capabilities` do Zernio: `officialTemplates:true, freeformOutside24h:false, qrPairing:false, mediaByUrl:true`.
- **§2.3 / P0-C — COLAPSA (esforço G→M):** **NÃO** construir contra a Graph API da Meta. Templates → endpoints de template do Zernio; broadcast → `POST /broadcasts/create-broadcast` (não portar o `broadcast-processor` da whatsapp-flow contra a Meta; manter só cadência/aquecimento/`dispatch_profiles` como orquestração **local opcional**). Manter local: `templateValidation`/`spamWords` (UX client-side), wizard/preview e tabela-espelho `templates`.
- **Credenciais:** `meta_connections` (access_token/app_secret/HMAC por WABA) → **substituída** por `zernio_connections(org_id, zernio_account_id, phone_number_id, channel, is_active)` + secret `ZERNIO_API_KEY` por org (cifrado, decisão 0.3.5). Sem gerir token/app_secret da Meta.
- **P0-A / inbound (dissolve o risco R6):** o substrato inbound do agente SDR passa a ser **um único webhook do Zernio** (todos os canais) → rotear pro `sdr-agent` ou humano por `whatsapp_ai_config.is_active`. Some o problema "dois webhooks na mesma instância Evolution".
- **§0.3.7 Graph API version:** irrelevante após migração (não chamamos a Graph API direto).
- **Multi-canal (bônus estratégico):** como o Zernio unifica IG/Messenger/Telegram/etc., o `meta-webhook` e o `omni-*` do FlowCRM também podem migrar pro Zernio — inbox omnichannel **e** o agente SDR passam a operar cross-channel com um só shape de request.
- **Roadmap:** Fase 0 constrói `ZernioTransport` como default (Evolution como fallback de migração); a Fase 2 vira "conectar Zernio (embedded signup) + templates via Zernio + broadcast via Zernio" — bem menor que a Fase 2 original.
- **Novos riscos (§6):** R14 lock-in/ponto único de falha (toda a mensageria num fornecedor único e novo); R15 assinatura do webhook a confirmar + migração dos números Evolution → Zernio.

---

## 0. Decisões em aberto (resolver ANTES de codar)

### 0.1 — O que é "Zernio"? (decisão-mãe, destrava o naming)

> **✅ RESOLVIDO em §0.0:** Zernio é uma **API de integração de mensageria** (zernio.com) que substitui Evolution + Cloud API oficial + Meta. `ZernioTransport` é o provider **primário**. A análise abaixo (que tratava 3 hipóteses) fica como registro de por que a arquitetura provider-agnostic já estava correta.

"Zernio" é hoje só o codinome do produto unificado. Não está decidido se é **(a)** rebrand/marca nova, **(b)** um novo provedor de WhatsApp para onde migrar o disparo, ou **(c)** outra infra.

**[RESOLVIDO — arquitetura à prova das 3 hipóteses]** Os três pilares convergem para a mesma recomendação, e ela é adotada como princípio de engenharia: trate **"zernio" como mais um valor do enum de provider de transporte de WhatsApp** (ao lado de `official`/`evolution_self_hosted`/`evolution_cloud`), e a **marca como camada de tema** (`src/contexts/ThemeContext.tsx`, que já existe). Consequências:
- **(a) só rebrand** → nenhuma mudança no transporte; `ZernioTransport` nunca é instanciado; muda-se apenas o `ThemeContext` + `metadata.json`/`package.json`.
- **(b) novo provedor de WhatsApp** → implementar `ZernioTransport` atrás da interface única `WhatsAppTransport` (§2.4); zero impacto no front e nos call-sites.
- **(c) outra infra** → idem (b) atrás da mesma interface.

Logo: **a decisão #0.1 é bloqueante apenas para naming/marca, não para a engenharia abaixo.** O blueprint segue desenhando a camada de transporte como **provider-agnostic** (§2.4) precisamente para não reescrever nada quando a decisão for tomada.

### 0.2 — Convergência das três linhagens de base

O portfólio roda **três famílias de fundação em paralelo** (detalhe em §4):
1. **Projeto Base Viver de IA** (minimalista: enum `admin/supervisor/agent`, funções `ensure-auth-trigger`/`validate-signup`/`store-api-key`, tokens de design "viver-de-ia");
2. **FlowCRM / "Documentação-mãe"** (genérico B2B, enum `owner/admin/member`, já com ferramental de remix — skill `flowcrm-remix` — e verticais entregues: CRM Jurídico Causa, CRM Automotivo);
3. **EduFlow → Nina → SDR** (linhagem que o `remix-of-nina-or-amenteira` herda; resíduo "EduFlow CRM" no `Sidebar.tsx`).

**[RESOLVIDO]** Eleger **FlowCRM como ponto único de convergência** (é o mais amplo, o único com ferramental de remix já em produção). Nina/SDR e a base minimalista viram **módulos/verticais do FlowCRM**, não linhagens próprias.

### 0.3 — Demais decisões que travam o plano

| # | Decisão | Default recomendado | Onde aprofunda |
|---|---------|---------------------|----------------|
| 0.3.1 | **Multi-tenant real vs single-org default.** O trigger `handle_new_user` joga **todo** signup novo como `member` da **primeira** org (`SELECT id FROM organizations LIMIT 1`). | Trocar por onboarding-por-convite (já há `invitations`/`invite-member`/`create_organization_for_user`). Pré-requisito de isolamento. | §1, §6 |
| 0.3.2 | **Stack WhatsApp canônico:** `whatsapp_*` (legado-vivo) vs `omni_*`/`channels`. | **[RESOLVIDO]** `whatsapp_*` = canônico de transporte+agente; `omni-send-message` = roteador cross-channel; `channels` = só IG/Messenger/voice. Ver §2.4. | §2, §4 |
| 0.3.3 | **Provider de IA canônico.** README diz Claude; código usa Gemini (`google/gemini-3-flash-preview` via Lovable Gateway, 45× `LOVABLE_API_KEY`). `whatsapp_ai_config.model` default `claude-sonnet-4` é **gravado e ignorado**. | Gemini via `_shared/ai-gateway.ts` como default; respeitar `whatsapp_ai_config.model` em vez de hardcode; BYOK multi-provider como item P1 (§3). | §3, §6 |
| 0.3.4 | **Billing/quotas** — inexistente (`organizations.plan` é só rótulo; sem Stripe/metering). | Definir antes de abrir multi-tenant externo; semear com cap de custo LLM (Garimpo-1 #4). | §5 Fase 4, §6 |
| 0.3.5 | **Criptografia de segredos.** Hoje texto plano (`whatsapp_instances.api_key`, `whatsapp_instance_secrets`, `org_secrets`, `integration_configs`, `google_oauth_tokens`). | Adotar AES-GCM (`analytics/_shared/crypto.ts`); criar secret `ENCRYPTION_KEY` (32 bytes) **antes** do 1º cadastro de WABA real. | §2.3, §6 |
| 0.3.6 | **`app_settings` singleton (`id=1`) do SDR.** Vaza cross-tenant. | **[RESOLVIDO]** Dissolver: campos comerciais → nova `org_commercial_settings(org_id …)`; config do agente → `whatsapp_ai_config` (já per-org). Ver §2.1 e §6. | §2.1, §6 |
| 0.3.7 | **Versão Graph API.** guru/whatsapp-flow usam `v22.0`; `omni-send-message` usa `v21.0`. | Padronizar `v22.0` numa constante `_shared/meta.ts`. | §2.3 |

---

## 1. Visão e arquitetura-alvo

**Princípio:** FlowCRM **subsume** clusters — ele já contém, como módulos internos, o domínio de quase metade do portfólio (propostas ≈ `fecha+`; reuniões ≈ `MeetingFlow`; roleplay/playbooks/DNA ≈ `treinamento-ia-de-vendas`; WhatsApp Evolution **e** Meta DM). Zernio = FlowCRM + 3 integrações P0 + garimpos selecionados, **sem trocar a fundação**.

### 1.1 Fundação mantida (não reescrever)

- **Tenancy discriminator-column:** quase toda tabela carrega `org_id UUID NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE`. Fonte da verdade da org = **`profiles.org_id`** (não `user_roles`). Front lê via `src/hooks/useOrg.ts` (`{ orgId: profile?.org_id ?? null }`) e **bloqueia render se `!orgId`** (padrão `Deals.tsx:288`).
- **RBAC:** enum `app_role = ('owner','admin','member')`; `user_roles(user_id, org_id, role)` `UNIQUE(user_id, org_id)`. Helpers `SECURITY DEFINER` (`consolidated_schema.sql:633-643`): `get_user_org_id(_user_id)`, `has_role(_user_id,_org_id,_role)`, `user_belongs_to_org(_user_id,_org_id)`.
- **Padrão RLS (todo módulo novo replica):** `ENABLE ROW LEVEL SECURITY` + 4 policies por `user_belongs_to_org(auth.uid(), org_id)` (SELECT/INSERT/UPDATE/DELETE). Escrita privilegiada → `has_role(...,'owner'|'admin')`.
- **⚠️ `role_permissions` é fachada:** existe e tem RLS, mas **nenhuma policy de outra tabela a consulta** e **nenhum `usePermission` no front**. Permissões finas do Zernio precisam ser implementadas de fato (hook canônico `usePermission` + espelho na RLS/edge), não só modeladas.
- **Padrão de dados canônico = `@tanstack/react-query`** (`QueryClient` já em `App.tsx:61-69`, staleTime 5min). Núcleo CRM legado usa `supabase.from` cru (35/47 páginas); **módulos novos padronizam react-query** com `queryKey: ['zernio-x', orgId]`.

### 1.2 Diagrama textual de módulos (alvo Zernio)

```
                         ┌────────────────────────────────────────────────────┐
                         │  ZERNIO (marca = ThemeContext)  ·  base = FlowCRM    │
                         └────────────────────────────────────────────────────┘
  ┌──────────────────────────────── CAMADA DE APRESENTAÇÃO (React + react-query) ───────────────────────────────┐
  │  CRM core (Deals/Contacts/Companies/Pipeline @dnd-kit) · Propostas /p/:slug · Contratos /c/:slug            │
  │  TypeFlow /f/:slug · Helpdesk · Reuniões/Atas · Roleplay · LiveCoach · Playbooks · Forecast                  │
  │  ► NOVOS: Catálogo · Orçamentos (HITL) · Templates WhatsApp · Broadcast oficial · RFV · DNA de vendas        │
  └──────────────────────────────────────────────────────────────────────────────────────────────────────────┘
  ┌──────────────────────────────────── TENANCY (org_id) + RBAC (owner/admin/member) ───────────────────────────┐
  │  profiles.org_id · user_belongs_to_org / has_role / get_user_org_id · RLS 4-policies em TODA tabela          │
  └──────────────────────────────────────────────────────────────────────────────────────────────────────────┘
  ┌──────── MOTORES (Edge Functions Deno) ─────────┐   ┌──────── IA ─────────┐   ┌──── TRANSPORTE WHATSAPP ────┐
  │ process-automation (move_deal_stage, …)        │   │ _shared/ai-gateway  │   │ _shared/transport.ts        │
  │ ► sdr-agent (loop tool-calling, P0-A)          │   │ callAiJson()        │   │ WhatsAppTransport (iface)   │
  │ ► quote-engine + search-products (catálogo)    │   │ google/gemini-3-    │   │  ├─ EvolutionTransport      │
  │ ► broadcast-processor (P0-C)                   │   │ flash-preview       │   │  ├─ MetaCloudTransport      │
  │ ► tg_quote_to_deal_stage (trigger, P0-B)       │   │ (BYOK = P1)         │   │  └─ ZernioTransport (stub)  │
  └────────────────────────────────────────────────┘   └─────────────────────┘   └─────────────────────────────┘
  ┌──────────────────────────────────────── DADOS (Postgres / Supabase) ────────────────────────────────────────┐
  │ CANÔNICO WhatsApp: whatsapp_instances (+provider_type) · whatsapp_conversations · whatsapp_messages          │
  │ CROSS-CHANNEL: channels (IG/Messenger/voice) · omni_conversations · omni_messages                            │
  │ OFICIAL: meta_connections (WABA, cifrado) · templates · broadcast_campaigns/recipients · message_events      │
  │ ORÇAMENTO: quotes · quote_items · quote_approvals · products · product_search_index (pgvector+pg_trgm+tsv)   │
  └──────────────────────────────────────────────────────────────────────────────────────────────────────────┘
```

---

## 2. As 3 integrações prioritárias (P0)

> **Infra compartilhada pelos 3 P0 — especificada UMA vez (em P0-C §2.4) e referenciada pelos demais:** a **camada de transporte provider-agnostic** `_shared/transport.ts`. O P0-A (SDR) reusa a fábrica para outbound; o P0-B (Kanban) **quase não toca transporte** (é um trigger de banco sobre `quotes`→`deals`); o P0-C (disparo oficial) é quem implementa a camada e o `MetaCloudTransport`.

### P0-A — Agente SDR conversacional

> **Fonte:** `remix-of-nina-or-amenteira` · **Decisão-mãe:** portar o domínio de orçamento quase as-is; **reimplementar o orquestrador enxuto** contra o schema do FlowCRM; **ramificar o webhook incumbente** do FlowCRM (não trazer o do SDR).

**Achado que muda tudo:** o FlowCRM **já tem o soquete do agente, mas não o motor.** A tabela `whatsapp_ai_config` (`org_id` UNIQUE, `is_active`, `model` default `claude-sonnet-4`, `system_prompt`, `auto_create_lead`, `lead_pipeline_id`, `lead_stage_id`, `max_ai_turns`, `working_hours`, `response_delay_ms`) existe no banco mas **só é referenciada em `src/integrations/supabase/types.ts`** — nenhuma edge function nem tela a consome. É um **scaffold morto, pré-provisionado exatamente para este agente**.

**O que NÃO é o agente:** `ai-copilot` ("Copilot") e `ai-sales-manager` ("Carlos") são copilots de **streaming, single-shot, para o operador humano** — sem tool-calling, sem estado, não escrevem no banco, não falam com o cliente. Incomparáveis ao orquestrador.

**O que trazer (arquivos/funções/tabelas fonte):**

| Origem (SDR) | Ação | Tamanho/nota |
|---|---|---|
| `nina-orchestrator/index.ts` (**4533 linhas**) | **Reimplementar lean** como `sdr-agent` (~600-800 linhas) | ~60% é código morto (§4) |
| → núcleo a portar | loop **fan-out + multi-turn pass** (máx. 3 passes, "multi-turn final pass" ~linha 3608); `QUOTE_TOOL_NAMES` dispatch → `quote-engine`; auto-resolução de `quote_id`/`product_id` alucinado; guards determinísticos de intenção (`BUY_INTENT`/`PAY_INTENT`/`PROMISE_PATTERN`, ~linha 3744); `aiTarget`/`aiFetch` (~linha 34) | — |
| `quote-engine/index.ts` | **Portar quase as-is** (+ `org_id`, sem singleton) | CRUD por action |
| `search-products/index.ts` | Portar (+ `org_id`); **fixar `embedQueryAuto`** → Gemini-only | ver §6 (bug de embedding) |
| `_shared/quote-math.ts` (+ `quote-math.test.ts`, 16 casos `Deno.test`) | Portar as-is | raríssimo: tem teste |
| `generate-quote-pdf/index.ts` | Portar (pdf-lib, Deno-friendly) | bucket `quote-pdfs` |
| `generate-product-embeddings`, `csv-catalog-ingest` | Portar (+ `org_id`); **mesmo engine Gemini do query path** | bucket `catalog-uploads` |
| `message-grouper`, `trigger-nina-orchestrator`→`trigger-sdr-agent`, `whatsapp-sender`; filas `message_grouping_queue`/`nina_processing_queue`/`send_queue` | Portar (+ `org_id`, RPCs de claim por org) | substrato inbound |

**Onde encaixa no FlowCRM:**
- **Substrato inbound (a decisão de maior risco):** uma instância Evolution aponta para **uma** URL de webhook → **não dá para rodar dois webhooks**. **Ramificar o `evolution-webhook` incumbente do FlowCRM**: quando `messages.upsert` chega para uma instância cujo `whatsapp_ai_config.is_active = true` e dentro de `working_hours`, **enfileirar** no pipeline do agente; senão, manter o caminho humano (`assign-conversation` + `classify-message-urgency`).
- **Config per-org:** `sdr-agent` lê tudo de `whatsapp_ai_config` (system_prompt/model/max_ai_turns/working_hours já existem lá).
- **Catálogo:** 100% net-new (FlowCRM **não tem** tabela `products`). Habilitar extensões `vector` (HNSW, `embedding vector(768)`, `hnsw.ef_search=100`), `pg_trgm` (gin_trgm_ops em `products.name`/`sku`/`product_synonyms.term`), `tsvector` pt-BR (`to_tsvector('portuguese', …)`). RPCs `hybrid_search_products_v2` (cosine HNSW + BM25 `ts_rank_cd` + trigram via **RRF k=60**) e `expand_query_with_synonyms` — **ambas ganham parâmetro `p_org_id` filtrado no corpo** (rodam com service-role → RLS bypassada → escopo de org explícito).

**Reconciliação de schema (single-tenant → org_id):**

| Tabela SDR | Ação | Adaptação |
|---|---|---|
| `products`/`product_search_index`/`product_synonyms`/`catalog_uploads` | criar | `+ org_id`; RLS `user_belongs_to_org`; RPCs recebem `p_org_id` |
| `quotes` | criar | `+ org_id`; **`next_quote_number` deixa de usar a sequence global `quote_number_seq`** → numeração per-org (senão números intercalam entre tenants); `contact_id` → `contacts` do FlowCRM |
| `quote_items`/`quote_approvals` | criar | `+ org_id`; `actor_id` → `auth.users`; trilha HITL |
| `stock_movements` | criar | `+ org_id`; `consume_stock_atomic(p_quote_id)` valida org |
| **`app_settings` (singleton `id=1`)** | **[RESOLVIDO] dissolver** | **Maior landmine silenciosa.** Campos comerciais (`hitl_mode`, `default_validity_days`, `default_tax_pct`, `default_freight`, `pix_key/holder/bank/instructions`, `payment_required`, `company_*`, `ai_engine`, `ai_model`) → nova **`org_commercial_settings(org_id …)`**; config do agente → `whatsapp_ai_config`. Auditar todo `.eq('id',1)` em `quote-engine`/`search-products`. |
| `contacts.lead_stage`/`lead_score` | **NÃO criar** | redirecionar para deal-stage (P0-B); agente upserta `contacts` por `phone`+`org_id` |
| `conversations`/`messages`/`nina_context` | **mapear** | → `whatsapp_conversations`/`whatsapp_messages` (`direction in/out`, `evolution_id`); rascunho `nina_context.quote` → `whatsapp_conversations.metadata jsonb` (ou coluna `agent_context jsonb`) |
| `dashboard_metrics` (view) | recriar | **não tem filtro de org** → agrega todos os tenants; reescrever org-scoped |

**Camada provider-agnostic:** o `sdr-agent` faz outbound via **`resolveTransport(orgId, instanceId).send(...)`** (§2.4) — reusa `EvolutionTransport` na Fase 1. O `quote-engine` hoje enfileira em `send_queue`+`whatsapp-sender`; manter esse caminho é o de menor reescrita, mas a chamada final passa pela mesma fábrica.

**Esforço:** catálogo+busca ≈ **M**; quote-engine+PDF+HITL ≈ **M**; **substrato inbound + agente lean ≈ L (maior bloco)**; reconciliação RLS/org transversal ≈ M.

---

### P0-B — Kanban automático com IA

**Como funciona hoje (FlowCRM):** `pipelines` → `pipeline_stages(pipeline_id, "order", win_probability)` → `deals(stage_id, status deal_status['open','won','lost'], qualification JSONB BANT, qualification_score)`. UI `src/components/crm/DealsKanban.tsx` com **@dnd-kit** (`handleDragEnd :274-288`: drop-zones `won-drop`/`lost-drop`). Persistência legado raw em `Deals.tsx:194-197` + realtime channel (`:164-175`).

**O trilho já existe, só não está ligado:** a edge `process-automation/index.ts` tem a action **`move_deal_stage`** (`:185-200`, acha stage por `ilike name` e `deals.update({stage_id})`), além de `assign_owner`/`create_task`/`create_note`. Mas `grep "process-automation"` no repo retorna **zero invocações** — o motor de automação é **órfão** (sem pg_cron, trigger ou chamada do front).

**O que trazer / onde encaixa — duas faces:**

1. **Progressão dirigida por orçamento (do SDR):** no SDR a progressão é por **trigger de banco** (`tg_quote_to_lead_stage` sobre `quotes`, escrevendo no enum `contacts.lead_stage`). **Não dá para portar o trigger do enum** — FlowCRM move **deals** (`deals.stage_id` UUID por org), não uma coluna text. **Modelo escolhido: 1 deal por quote** (`deals.quote_id` novo, `deals.title = quote_number`, `deals.value = total`). Substituir por **`tg_quote_to_deal_stage()`** (`AFTER INSERT/UPDATE` de `status` em `quotes`, `SECURITY DEFINER`), idempotente:

```sql
CREATE OR REPLACE FUNCTION public.tg_quote_to_deal_stage()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_cfg public.whatsapp_ai_config%ROWTYPE; v_stage uuid; v_deal uuid;
BEGIN
  SELECT * INTO v_cfg FROM public.whatsapp_ai_config WHERE org_id = NEW.org_id;
  v_stage := COALESCE((v_cfg.quote_stage_map ->> NEW.status)::uuid, v_cfg.lead_stage_id);  -- mapa per-org
  SELECT id INTO v_deal FROM public.deals WHERE org_id = NEW.org_id AND quote_id = NEW.id;
  IF v_deal IS NULL THEN
    INSERT INTO public.deals (org_id, title, value, stage_id, contact_id, status, quote_id)
    VALUES (NEW.org_id, NEW.quote_number, NEW.total, v_stage, NEW.contact_id, 'open', NEW.id) RETURNING id INTO v_deal;
  ELSE
    UPDATE public.deals SET stage_id = COALESCE(v_stage, stage_id), value = NEW.total,
      status = CASE WHEN NEW.status='paid' THEN 'won'
                    WHEN NEW.status IN ('rejected','expired') THEN 'lost' ELSE 'open' END,
      updated_at = now() WHERE id = v_deal;
  END IF; RETURN NEW;
END $$;
```
Mapa `quote_status → stage_id` per-org via nova coluna `whatsapp_ai_config.quote_stage_map jsonb` (chaves já existentes `lead_pipeline_id`/`lead_stage_id` como fallback). HITL: `pending_approval` → stage "Aguardando aprovação"; `paid`→`won`, `rejected/expired`→`lost`. Move manual do card continua possível (o trigger só dispara em mudança de `quotes.status`).

2. **Auto-move por IA (reusando o motor órfão):** nova edge `zernio-deal-autopilot` que recebe `deal_id`, reúne contexto (`whatsapp_messages`/`omni_messages`, `activities`, `deals.qualification` BANT), chama `callAiJson` (`_shared/ai-gateway.ts`) com schema `{ suggested_stage_id, confidence, reason }`, e **reutiliza `move_deal_stage`** (ou invoca `process-automation` — de quebra liga o motor órfão). Gatilho: (a) DB trigger `AFTER INSERT ON whatsapp_messages` → `pg_net`/edge; (b) pg_cron varrendo deals `open` parados; (c) ao gerar `generate-conversation-summary`. **Auditoria obrigatória:** gravar em `automation_logs` e/ou `audit_logs` (explicabilidade é essencial num auto-move). IA de apoio já existe: `ai-sales-manager`, `forecast-diagnose`, `ai-insights`, `DealQualification.tsx`.

**Reconciliação de schema:** mínima — só `deals.quote_id uuid` (FK `quotes`) + `whatsapp_ai_config.quote_stage_map jsonb`. Sem novas tabelas.

**Camada provider-agnostic:** **não aplicável** — P0-B é puramente DB-trigger + IA sobre tabelas internas; não toca transporte de WhatsApp.

**Esforço:** gatilho Kanban ≈ **S**; `zernio-deal-autopilot` + auditoria ≈ **M**.

---

### P0-C — Disparo oficial via **Zernio** + templates

> **⚠️ ATUALIZADO por §0.0 (Zernio DEFINIDO):** **NÃO** construir contra a Graph API da Meta. Submissão/listagem de template e broadcast passam pelos endpoints do **Zernio** (`GET /whatsapp/get-whatsapp-templates`, `POST /broadcasts/create-broadcast`); `meta_connections` → `zernio_connections` + `ZERNIO_API_KEY`. Esforço **G→M**. O texto abaixo (Graph API v22, `submit-template`, `broadcast-processor`) vira **referência de migração/legado** — o resultado (templates aprovados + disparo robusto) agora é entregue pelo Zernio. Continuam válidos: `templateValidation`/`spamWords`/wizard/preview (UX) e a tabela-espelho `templates`.

> **Fontes de garimpo (agora referência):** `meta-template-guru` (templates), `whatsapp-flow-api-oficial-remix` (broadcast + envio oficial), `remix-of-whatsapp-api-analytics` (webhook HMAC + cifra).

**O GAP do FlowCRM:** tem transporte **não-oficial** (Evolution) e DM Meta (IG/Messenger via `omni-send-message`/`meta-webhook`), mas **não tem**: submissão/aprovação oficial de template, sync de status/quality, envio via Cloud API `/{phone_number_id}/messages`, broadcast robusto, credencial WABA, webhook de status/custo com HMAC, segredos cifrados.

**O que trazer (arquivos/funções/tabelas fonte):**

| Capacidade | Origem | Notas de lift |
|---|---|---|
| Submissão oficial de template | guru `submit-template/index.ts` (423 ln) | `uploadMediaToMeta()` (`:10-44`), `resolveConnection()` (`:46-98`, **adaptar user_id→org_id**), erro de nome duplicado `error_subcode 2388024` (`:249-334`) — manter |
| Sync status/quality | guru `sync-template-status/index.ts` (196 ln) | `GET /{waba_id}/message_templates?limit=250`; cron 15min |
| Gerar template por copy | guru `generate-templates-from-copy` (416 ln) | **adaptar para `_shared/ai-gateway.ts`** (não chamar o gateway direto) |
| Validação local | guru `src/lib/templateValidation.ts` (332 ln), `spamWords.ts`, `metaLanguages.ts` | client-side, zero backend; regex `^[a-z0-9_]+$`, limites char/emoji, variáveis posicionais sequenciais |
| Wizard + preview | guru `src/components/wizard/Step*.tsx`, `preview/WhatsApp{Bubble,Buttons,Preview}.tsx` | nova rota `/whatsapp/templates/new` |
| Envio oficial unitário | whatsapp-flow `send-meta-message/index.ts` (187 ln) | **coração do `MetaCloudTransport`**; `POST graph.facebook.com/v22.0/{phone_number_id}/messages` → `messages[0].id` |
| Broadcast robusto | whatsapp-flow `broadcast-processor/index.ts` (485 ln) | **lock atômico via `next_batch_at`** (`:39-104`, `LOCK_DURATION_S=90`), `MAX_EXECUTION_MS=50000`+`selfInvoke` (`:407-409`), jitter `getRandomDelay`, spintax `resolveSpintaxWithIndices`. **Descartar no MVP:** rotação de mídia + TTS ElevenLabs (`:124-252`) |
| Perfis de aquecimento | whatsapp-flow `dispatch_profiles` (seeds Conservador/Moderado/Agressivo) | reduz risco de ban de número novo |
| Webhook status/custo + HMAC | analytics `webhook/index.ts` | **único dos 3 que valida assinatura**: `verifyHmac()` (`:11-28`, constant-time), captura `pricing_amount numeric(10,6)` → upsert `message_events onConflict (message_id,status)` |
| Cifra de segredos | analytics `_shared/crypto.ts` | AES-GCM `base64(iv[12]||ct+tag)`, chave `ENCRYPTION_KEY` |

**Onde encaixa:** o switch `ch.type` do `omni-send-message` (`:36-60`) é o **ponto de inserção** do transporte. `campaign-dispatcher` (disparo ingênuo `rate_per_hour/60`, sem lock/lote/template) é **substituído** por `broadcast-processor`.

**Reconciliação de schema (single-tenant → org_id):** as fontes usam `user_id` (guru/analytics) ou RLS pública (whatsapp-flow). **Tudo para `org_id`.**

- **[RESOLVIDO] `meta_connections` é o lar das credenciais WABA** (supera a ideia frouxa de dobrar creds em `channels.config`). Fusão guru+analytics **com cifra**:
```sql
CREATE TABLE public.meta_connections (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  label text NOT NULL, waba_id text NOT NULL, phone_number_id text NOT NULL,
  display_phone_number text,
  access_token_encrypted text NOT NULL,            -- AES-GCM
  app_secret_encrypted text,                       -- p/ HMAC do webhook
  webhook_verify_token text NOT NULL DEFAULT encode(gen_random_bytes(24),'hex'),
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now(),
  UNIQUE(org_id, waba_id, phone_number_id)
);
-- RLS: SELECT por user_belongs_to_org; escrita de credenciais restrita a owner/admin
```
- **[RESOLVIDO] `templates` (guru, tem `validation_score`/`labels`) supera `meta_templates` (whatsapp-flow)** — descartar o duplicado.
- `whatsapp_instances.provider_type` já tem CHECK `('official','evolution_self_hosted','evolution_cloud')` + `meta_connection_id` — **o modelo provider-agnostic já nasce aqui**; adicionar `'zernio'`.
- `broadcast_campaigns`/`broadcast_recipients`/`dispatch_profiles` (+`org_id`) **coexistem** e **deprecam** `campaigns`/`campaign_recipients`.
- `channels` do FlowCRM (IG/Messenger DM) é **outra entidade** — manter separado de `meta_connections`.

#### 2.4 Camada de transporte PROVIDER-AGNOSTIC — **[RESOLVIDO] especificação única**

> **⚠️ §0.0 (Zernio DEFINIDO):** `ZernioTransport` é o provider **PRIMÁRIO** (base `https://zernio.com/api/v1`, `Authorization: Bearer sk_…`, conexão via Embedded Signup); `provider_type` default `'zernio'`. `EvolutionTransport`/`MetaCloudTransport` = **legado de migração** (fallback durante a transição). A interface abaixo permanece exatamente a mesma — só muda qual implementação é a default.

> Os Pilares A e C desenharam **a mesma camada duas vezes, de forma incompatível** (A: `_shared/whatsapp/` keyed off `channels.provider`/`omni_provider`; C: `_shared/transport.ts` keyed off `whatsapp_instances.provider_type`). **Decisão consolidada — vence o design de C (mais concreto):**
> - **Arquivo único:** `supabase/functions/_shared/transport.ts`.
> - **Chave de seleção do provider:** `whatsapp_instances.provider_type` (+ `meta_connections` para credenciais Meta/Zernio).
> - **`channels.type` é reservado para roteamento de TIPO de canal** (whatsapp/instagram/messenger/voice), **nunca** para seleção de provider.
> - **Vocabulário de provider único:** `"evolution_self_hosted" | "evolution_cloud" | "official" | "zernio"`.

```ts
// supabase/functions/_shared/transport.ts  (interface única, reusada nos 3 P0 e na tabela mestra)
export type ProviderType = "evolution_self_hosted" | "evolution_cloud" | "official" | "zernio";
export interface TransportCapabilities {
  officialTemplates: boolean;   // true: Meta Cloud / Zernio-oficial; false: Evolution
  freeformOutside24h: boolean;  // true: Evolution; false: Meta (fora da janela 24h exige template aprovado)
  qrPairing: boolean;           // true: Evolution; false: Meta (credencial)
  mediaByUrl: boolean;
}
export interface SendInput {
  orgId: string; instanceId: string; to: string;  // E.164
  kind: "text" | "image" | "video" | "document" | "audio" | "template";
  content?: string; mediaUrl?: string; mime?: string; caption?: string; fileName?: string;
  template?: { name: string; language: string; variables?: Record<string,string[]>;
               headerMedia?: { type: string; url: string } };
}
export interface SendResult { ok: boolean; providerMessageId: string | null; raw: unknown; error?: string; }
export interface WhatsAppTransport {
  readonly provider: ProviderType; readonly capabilities: TransportCapabilities;
  send(input: SendInput): Promise<SendResult>;
  getStatus(instance): Promise<{ status: string; qr?: string }>;
  connect?(instance): Promise<{ qr?: string; status: string }>;  // só Evolution (QR)
}
export async function resolveTransport(orgId: string, instanceId: string): Promise<WhatsAppTransport>;
```

Implementações: **`EvolutionTransport`** (embrulha `evoFetch()` de `_shared/evolution.ts`; `send(kind:"template")` lança erro de capacidade), **`MetaCloudTransport`** (lógica de `send-meta-message`, lê `meta_connections` decifrado), **`ZernioTransport`** (stub atrás da mesma interface, preenchido só se a decisão #0.1 for "provedor").

**Call-sites que passam a apontar para a fábrica:**
| Antes | Depois |
|---|---|
| `omni-send-message` switch `ch.type` (`:36-60`) | `resolveTransport(orgId, instanceId).send(...)` (delega `type=whatsapp`) |
| `campaign-dispatcher` → `evolution-send-message` | `broadcast-processor` → `resolveTransport().send()` |
| `process-automation` action `send_whatsapp` | `resolveTransport().send()` |
| `evolution-send-message` | vira o "driver" interno do `EvolutionTransport` |

**[RESOLVIDO] Stack WhatsApp canônico** (decisão 0.3.2): `whatsapp_*` = canônico de transporte+agente; **`omni-send-message` permanece o roteador cross-channel** que delega `type=whatsapp` à fábrica; `channels` fica só com IG/Messenger/voice. Os três P0 já resolvem isso de facto (SDR escreve em `whatsapp_*`; disparo oficial constrói sobre `whatsapp_instances`+`meta_connections`; transporte chaveia por `whatsapp_instances`).

**Templates oficiais (HSM) — net-new:** nova `whatsapp_templates`/`templates` (guru) + caminho `sendTemplate` (necessário fora da janela 24h do Cloud API) + UI em `components/omni/OmniCampaigns.tsx` para escolher template aprovado.

**Esforço:** Fundação (cifra+`meta_connections`) ≈ **P**; Templates oficiais ≈ **M**; Transporte provider-agnostic ≈ **M**; Broadcast ≈ **G**; Webhook status/custo+HMAC ≈ **M**.

---

## 3. Catálogo de garimpo (tabela mestra)

> Deduplicado entre os 5 documentos. Repetições cross-doc colapsadas em **uma** linha: HMAC+AES-GCM (Pilar C §5.3 = Garimpo-1 #14); BYOK multi-provider (Garimpo-1 #15 = Garimpo-2 #10); flow-executor/xyflow (Pilar C §3.4 = Garimpo-1 #5). **[A]** = roda sobre dados que o FlowCRM já tem; **[B]** = gated pelo canal oficial; **[C]** = subsistema novo.

### 3.1 — P0 (as 3 integrações prioritárias)

| Feature | Fonte | Delta? | Valor | Esforço | Prioridade |
|---|---|---|---|---|---|
| Agente SDR conversacional (loop tool-calling + catálogo→orçamento→PDF) | `remix-of-nina-or-amenteira` | Sim (motor; `whatsapp_ai_config` é scaffold morto) | Alto | L | **P0** |
| Catálogo + busca híbrida (pgvector HNSW + pg_trgm + tsvector pt-BR + RRF) | `remix-of-nina-or-amenteira` | Sim (FlowCRM não tem `products`) | Alto | M | **P0** |
| Kanban automático (trigger `quotes`→`deals` + auto-move IA) | SDR + `process-automation` órfão | Sim (trilho `move_deal_stage` existe, 0 invocações) | Alto | S–M | **P0** |
| Disparo oficial Meta Cloud + submissão/aprovação de template | guru + whatsapp-flow + analytics | Sim (ausente) | Alto | G | **P0** |
| Camada transporte provider-agnostic (`_shared/transport.ts`) | infra (Pilar A+C) | Sim | Alto (infra) | M | **P0** |

### 3.2 — Garimpo cluster vendas/WhatsApp/analytics (Garimpo-1)

| Feature | Fonte | Delta? | Valor | Esforço | Prioridade |
|---|---|---|---|---|---|
| 1. Anonimização LGPD de conversas/transcrições (`anonymize.server.ts`, com testes) `[A]` | treinamento-ia-de-vendas | Sim | Alto (compliance, pré-req de IA sobre conversa real) | P | **P1** |
| 2. Extração de "DNA de vendas" (objeções+win-rate, antipadrões n-gram+lift, score/vendedor) `[A]` | treinamento-ia-de-vendas | Sim (motor) | Alto (mais diferenciada do lote) | M–G | **P1** |
| 3. Export fine-tune (system_prompt, few-shot, RAG, **JSONL OpenAI/Gemini**) `[A]` | treinamento-ia-de-vendas | Sim | Alto ("seu CRM treina sua IA") | M | **P1** (dep #2) |
| 4. Cap/governança de custo LLM (`llm-cost.server.ts` + `llm_usage`) `[A]` | treinamento-ia-de-vendas | Sim | Médio-alto (semente de billing) | P–M | **P1** |
| 5. Motor de flows visual xyflow + executor conversacional (= Pilar C §3.4) `[C]` | whatsapp-flow `flow-executor` (771 ln) | Sim (multi-turno `wait_for_reply`) | Alto (substrato SDR no-code) | G | **P2** (épico; RLS aberta na origem) |
| 6. Spintax (`{a\|b\|c}`) (`src/lib/spintax.ts`) `[A]` | whatsapp-flow | Sim (pequeno) | Médio (entregabilidade) | P | **P1** (já entra no broadcast) |
| 7. Mapeamento de colunas CSV por IA (`ai-column-mapper`) `[A]` | whatsapp-flow | Sim (UX) | Médio | P | **P1** |
| 8. TTS de áudio WhatsApp + perfis de voz (`voice_profiles`) `[A]` | whatsapp-flow | Sim | Médio | P–M | **P2** |
| 9. Fila durável de jobs c/ claim atômico (`claim_pending_jobs`) `[A]` | treinamento-ia-de-vendas | Parcial | Médio (infra p/ #2/#3/#8) | M | **P1** |
| 10. Quality score conversa + coach assíncrono de texto `[A]` | treinamento-ia-de-vendas | Parcial (LiveCoach é voz; aqui é texto) | Médio | M | **P2** (dep #1/#9) |
| 11. Editor TipTap reescrita inline por IA (slash-command) `[A]` | whatsapp-flow | Parcial | Médio-baixo (UX) | P–M | **P2** |
| 12. Dashboard analytics/custos/ROI WhatsApp OFICIAL `[B] GATED` | whatsapp-api-analytics | Sim | Alto **condicionado** ao canal oficial | M–G | **P2** (após P0-C) |
| 13. ROI por campanha (custo por resultado) `[B] GATED` | whatsapp-api-analytics | Sim | Alto **condicionado** | M | **P2** (após P0-C) |
| 14. Webhook HMAC + cifra AES-GCM de tokens (= Pilar C §5.3) `[B]` | whatsapp-api-analytics `webhook`+`_shared/crypto.ts` | Parcial | Médio (segurança) | P–M | **P0** (já é fundação do P0-C) |
| 15. Multi-provider IA BYOK (Claude/OpenAI/Gemini) (= Garimpo-2 #10) `[A]` | analytics + rfv-studio | Parcial | Médio (estratégico, anti-lock-in) | M | **P1** |
| 16. fecha+ templates visuais de proposta + "hot zones" `[A]` | proposta-forge-ai | Parcial/baixo (núcleo já existe) | Baixo-médio | P–M | **P2** |

### 3.3 — Garimpo domínios isolados (Garimpo-2)

| Feature | Fonte | Delta? | Valor | Esforço | Prioridade |
|---|---|---|---|---|---|
| 1. Motor RFV (Recência/Freq./Valor) + 11 segmentos (`calculate_rfv`, `NTILE` adaptativo, `segmentRules.ts`) | rfv-studio-remix | Sim (FlowCRM não tem RFV) | Alto **se houver recompra**; marginal p/ venda única | M | **P1** (decidir "transação"=won-deal?) |
| 2. Importação de transcrições Fireflies (`import-fireflies`, GraphQL, dedup) | via-painel (MeetingFlow) | Sim | Alto (captura calls off-CRM Zoom/Meet/Teams) | P–M | **P1** (quick win) |
| 3. Busca FTS pt-BR + Q&A sobre reuniões (`fts tsvector`+GIN, `ask-meetings` LLM) | via-painel (MeetingFlow) | Sim (**FTS, não vetorial**) | Alto | M | **P1** |
| 4. Análise de churn com IA (`analyze-churn`, tool-calling estruturado) | rfv-studio-remix | Sim (parcial; IA atual é forecast futuro) | Médio | P–M | **P2** (dep RFV) |
| 5. Geração de campanha por segmento RFV (`generate-campaign`) | rfv-studio-remix | Só acoplado ao RFV (isolado é redundante c/ ai-email) | Médio c/ #1; Baixo sozinho | P | **P2** (dep RFV) |
| 6. Sync Google Calendar via iCal (`sync-google-calendar`) | via-painel | Sim | Médio (table-stakes) | P | **P2** |
| 7. Notificações Slack (`send-slack-notification`) | via-painel | **Parcial** — FlowCRM já tem `slack-connect`/`slack-send-test` | Médio | P | **P2** (verificar overlap) |
| 8. Wizard import CSV/XLSX c/ mapeamento (`ImportWizard`) | rfv-studio-remix | Talvez (overlap c/ import/API existente) | Médio (enabler RFV) | P | **P2** |
| 9. Webhook idempotente de transações + tokens revogáveis (`payment_webhook_tokens`) | rfv-studio-remix | Parcial (overlap c/ API Bearer `fc_xxx`) | Baixo-médio | P | **P2** (enabler RFV) |
| 10. Abstração IA multi-provider Claude-first BYOK (= Garimpo-1 #15) | rfv-studio-remix `src/lib/anthropic.ts` | Sim (vs `_shared/ai-gateway.ts`) | Médio (plataforma) | M | **P1** |
| — OnboardIA (onboarding RH) | hire-smooth-ride | **FORA DE ESCOPO** (domínio People/RH, não vendas) | — | — | **NÃO TRAZER** |

### 3.4 — ⛔ JÁ EXISTE NO FlowCRM — NÃO TRAZER (não recontar como ganho)

- **Núcleo proposta-forge / fecha+** (briefing→IA→proposta→link público `/p/:slug`→tracking→insights→follow-up multicanal) → já é nativo (`proposal-generate-ai`, `proposal-public-get`, `proposal-track-event`, `proposal_followups`). Só faltam refinamentos `[A]` item 16.
- **Atas/transcrição de reuniões por IA** (Daily.co/ElevenLabs/Twilio) → já tem (`meeting-transcribe`/`generate-minutes`/`approve`). **Só** Fireflies-import (#2) e busca (#3) são deltas.
- **Extração de action items de reunião → tarefas/Kanban** → atas já emitem ações; no máximo vínculo ata→Kanban é refinamento P, **não é delta**.
- **Cliente Evolution / criar instância / QR / envio** → já tem (`evolution-instances`/`evolution-send-message`/`evolution-webhook`/`whatsapp-media`).
- **Roleplay / LiveCoach de voz / atas de reunião** → já tem (`roleplay-chat`, `livecoach-*`, `meeting-*`).
- **`validate-whatsapp-numbers` / normalização de telefone BR** → FlowCRM já valida (`prospecting-validate-whatsapp`, `normalizePhone` em `_shared/evolution.ts`).
- **Automações trigger→conditions→actions, email sequences/templates** → já tem (`automations`, `process-automation`, `email_sequences`).
- **Kanban @dnd-kit, RBAC owner/admin/member, multi-tenant org_id, onboarding/wizard, PDF via pdf-lib** → já tem (`DealsKanban.tsx`, `contract-render-pdf`).
- **`templateValidation`/`spamWords`/submissão de template do meta-template-guru** → **NÃO** é "já existe"; é P0-C (trazer). Só está aqui para evitar confusão com o que o Garimpo-1 marcou "fora do lote dele".

---

## 4. Reconciliação de dados e as três linhagens de base

O risco estratégico que estes projetos expõem: **três famílias de fundação rodando em paralelo.** Convergir tudo em **uma** (FlowCRM).

| Linhagem | Marcadores técnicos | Destino |
|---|---|---|
| **1. Projeto Base Viver de IA** (minimalista) | enum `admin/supervisor/agent`; funções `ensure-auth-trigger`/`validate-signup`/`store-api-key`; tokens design "viver-de-ia" | **Aposentar** como base. Padrões úteis (BYOK, store-api-key cifrado) viram features do FlowCRM. |
| **2. FlowCRM / "Documentação-mãe"** | enum `owner/admin/member`; `handle_new_user`/`create_organization_for_user`/`bootstrap_org_owner`; skill `flowcrm-remix` em produção; verticais Jurídico Causa + Automotivo entregues | **PONTO DE CONVERGÊNCIA (Zernio).** |
| **3. EduFlow → Nina → SDR** | resíduo "EduFlow CRM" no `Sidebar.tsx`; enum `app_role admin\|user`; `nina_context jsonb`; nomes hardcoded (`mateus`/`igor`/`fe`) | **Extrair o módulo bom** (catálogo→orçamento→PDF, busca híbrida) para o FlowCRM; **descartar o resto.** |

### 4.1 Como convergir (mecânica)

- **Tenancy:** FlowCRM usa `user_belongs_to_org(uid, org_id)` + `has_role(uid, org_id, role)` + `get_user_org_id(uid)` sobre `profiles.org_id`. O SDR usa `has_role(uid,'admin')` single-tenant. **Toda tabela liftada ganha `org_id NOT NULL FK organizations ON DELETE CASCADE` + 4 policies `user_belongs_to_org`.** Como agente/quote-engine rodam com **service-role (RLS bypassada)**, o escopo de org é **explícito no código E nos parâmetros das RPCs** (`p_org_id` em `hybrid_search_products_v2`/`expand_query_with_synonyms`).
- **Singleton `app_settings (id=1)` → dissolvido** (decisão 0.3.6): `org_commercial_settings(org_id)` + `whatsapp_ai_config`. **Auditar todo `.eq('id',1)`.**
- **Numeração e métricas org-scoped:** `next_quote_number` per-org (não `quote_number_seq` global); `dashboard_metrics` (view sem filtro de org) reescrita org-scoped.
- **Identidade:** limpar `metadata.json`/`package.json` ("Viver de IA - SaaS Platform"), resíduos "EduFlow CRM", nomes hardcoded.

### 4.2 Código morto do Nina que **NÃO** deve vir (descartar — Pilar B §5.3)

Vive todo dentro de `nina-orchestrator/index.ts` (4533 ln, ~60% morto) e funções satélites:
- **Agendamento:** `create/reschedule/cancel_appointment` (+ `*FromAI`), `pipeline-stage-notification`, `seed-appointments`, closer round-robin + webhook n8n.
- **Motor multi-agente inteiro:** `resolveFlowAgent`/`executeAgentCall`/`evaluateRouterAndTransition`/`handleNodeTransition`/`followNextEdge`/`checkAgentTimeout`; nós router/department/sub_agent/ai_classifier/delay/tag/webhook; `AgentFlowBuilder.tsx`. *(Nota: a capacidade conversacional multi-turno reaparece como item P2 #5 — mas reimplementada org-aware, não este código.)*
- **TTS ElevenLabs:** `send_audio_response`, `generateAudioElevenLabs`, `synthesizeSpeech`, bucket `audio-messages`, `test-elevenlabs-tts`.
- **Image-gen:** `send_image_response`, `generateImage` (gpt-image-1).
- **Caminho legado consultivo "Viver de IA":** `search_products`+`send_product_image`+`price_tier`/ocultação de preço + `handoff_to_consultant` (telefone "Jonatas" hardcoded) — **contradiz** o agente de orçamento. Manter **só** `search_catalog` + tools de orçamento.
- **Duplicações que o FlowCRM já faz:** `followup-*`/`followup-ai-chat`/`followup-enroller` (→ email sequences + automations), `broadcast-processor`/`whatsapp-sender` de massa (→ campaigns/`campaign-dispatcher`, futuramente `broadcast-processor` oficial), `rag-search`/`generate-embeddings*`/knowledge upload (→ `kb_articles`), `sync-tiny-products` (ERP-específico).
- **Tabelas mortas no SDR (não migrar):** `deals`/`deal_activities`/`pipeline_stages` legados do Nina, `appointments`, `broadcast_campaigns/recipients` do Nina, `followup_*`, `agent_flows/_nodes/_edges`, `knowledge_files/chunks`, `rag_query_logs`, `tiny_sync_jobs`.

---

## 5. Roadmap em fases

> Sequência respeita as dependências fortes: **transporte deve existir antes do outbound do SDR**; **broadcast oficial exige template aprovado + transporte**; **analytics de custo exige `providerMessageId` emitido no envio.**

### Fase 0 — FlowCRM como base + decisão de transporte (fundação)

**Entregáveis:**
- Decisão #0.1 ("o que é Zernio") registrada; rebrand mínimo via `ThemeContext` + `metadata.json`/`package.json`.
- Hardening pré-convergência: **suíte de testes de RLS** (isolamento por org) + contrato das edge functions; reconciliar a "Documentação-mãe" (docs 02/07) com o código (64 funções, não 14; WhatsApp ativo, não "legado").
- Secret `ENCRYPTION_KEY` (32 bytes) criado; `_shared/crypto.ts` liftado; constante `_shared/meta.ts` (Graph `v22.0`).
- `_shared/transport.ts` com `WhatsAppTransport` + **`EvolutionTransport`** + `resolveTransport()` (`ZernioTransport` stub). `provider_type` ganha `'zernio'`.
- Onboarding-por-convite (trocar o default single-org de `handle_new_user`).

**Critério de pronto:** um teste prova que org A não lê dados de org B em ≥10 tabelas-núcleo; `omni-send-message` roteia WhatsApp via `resolveTransport()` sem regressão; rebrand não quebra nenhuma rota; `EvolutionTransport.send` passa por teste de contrato.

### Fase 1 — Agente SDR + Kanban auto + catálogo/busca híbrida

**Entregáveis:**
- DB catálogo (extensões `vector`/`pg_trgm`/`tsvector`; `products`/`product_search_index`/`product_synonyms`; RPCs com `p_org_id`); buckets `catalog-uploads`/`quote-pdfs`.
- DB orçamento (`quotes`/`quote_items`/`quote_approvals`/`stock_movements`; `org_commercial_settings`; `next_quote_number` per-org); edge desacopladas (`search-products`, `quote-engine`, `generate-quote-pdf`, `csv-catalog-ingest`, `generate-product-embeddings`) org-aware, **sem singleton**.
- Gatilho Kanban (`deals.quote_id` + `tg_quote_to_deal_stage` + `quote_stage_map`) + `zernio-deal-autopilot` com auditoria em `automation_logs`.
- Substrato inbound (filas com `org_id` + `message-grouper` + cron de claim) + **branch no `evolution-webhook`** por `whatsapp_ai_config.is_active`.
- `sdr-agent` (núcleo lean) ligado a `whatsapp_ai_config`, **Gemini end-to-end**, outbound via `resolveTransport()` (`EvolutionTransport`).
- Frontend `Catalogo`/`Orcamentos`(HITL)/`Sinonimos`/`Estoque` + hooks react-query.

**Critério de pronto:** cliente manda "5 sacos de cimento" no WhatsApp → agente busca catálogo, monta orçamento, gera PDF, e o card de deal aparece/move no Kanban automaticamente; modo `supervised` segura no stage "Aguardando aprovação"; `quote-math.test.ts` verde.

### Fase 2 — Disparo oficial Meta + templates

**Entregáveis:**
- `meta_connections` (cifrado, RLS owner/admin) + UI "Conectar WABA"; `templates` (guru) + wizard + preview + `templateValidation`.
- `submit-template` + `sync-template-status` (org-aware, cron 15min); `generate-templates-from-copy` via `_shared/ai-gateway.ts`.
- **`MetaCloudTransport`** (lógica de `send-meta-message`) plugado em `resolveTransport()`.
- `broadcast-processor` (lock/lote/self-invoke/jitter/spintax) + `broadcast_campaigns/recipients` + `dispatch_profiles`; **deprecar `campaign-dispatcher`**.
- Webhook status/custo + HMAC (`message_events`, pricing); casar `providerMessageId`.

**Critério de pronto:** criar→validar→submeter→aprovar template; disparar broadcast com template aprovado para N destinatários sem corrida; webhook valida HMAC e popula `message_events` com custo/entrega casados ao envio.

### Fase 3 — Garimpos P1

**Entregáveis (ordem valor/esforço):** Fireflies-import (#2 G2) → Busca FTS+Q&A reuniões (#3 G2) → bloco DNA `[1 anonimização → 2 DNA → 3 export]` (G1) + cap de custo LLM (#4 G1) → RFV (#1 G2, **após decidir "transação"=won-deal vs faturamento**) + churn (#4 G2) → BYOK multi-provider (#15 G1 = #10 G2) → spintax (#6 G1, já no broadcast) + CSV-mapper IA (#7 G1) + fila de jobs (#9 G1).

**Critério de pronto:** cada feature roda org-scoped, com teste de isolamento; DNA gera JSONL a partir de conversas anonimizadas; busca responde "o que o cliente falou sobre preço?" sobre o acervo de atas.

### Fase 4 — Garimpos P2 + Billing

**Entregáveis:** dashboards analytics/ROI oficial (#12/#13 G1, agora destravados pelo canal oficial da Fase 2); motor de flows conversacionais xyflow (#5 G1, épico, hardening de RLS); TTS WhatsApp (#8), TipTap inline (#11), Calendar/Slack (#6/#7 G2), churn-campaign (#5 G2); **Billing/quotas** (Stripe + metering, ancorado no cap de custo LLM da Fase 3 e na fricção 5.5 do Pilar A).

**Critério de pronto:** uma org tem plano/limite de IA e disparo aplicado; estourar o cap bloqueia + alerta o admin; flows conversacionais passam por hardening de RLS antes de qualquer uso real.

---

## 6. Riscos e guardrails

| # | Risco | Evidência | Mitigação |
|---|-------|-----------|-----------|
| R1 | **Testes ≈ 0 na base** — todo bug se propaga a cada vertical/módulo | só `src/test/example.test.ts`; Vitest/Playwright configurados, sem suíte; 0 testes p/ 64 edge functions | **Fase 0 bloqueante:** suíte de RLS (isolamento org) + contrato das edges, **antes** de empilhar P0. Copiar o padrão `quote-math.test.ts` (`Deno.test`) para o core financeiro/forecast. |
| R2 | **Docs-mãe defasadas** — cada remix herda premissas erradas | docs/07 lista 14 funções (há 64); docs/02 diz WhatsApp "desativada" (é o stack **primário**) | Regenerar docs 02/07 a partir do filesystem; **o código é a verdade**, não os docs. |
| R3 | **Dual-stack WhatsApp** (`whatsapp_*` vs `omni_*`/`channels`) | dois conjuntos de tabelas/funções paralelos | **[RESOLVIDO]** Layering único (§2.4): `whatsapp_*` canônico; `omni-send-message` roteador; `channels` só IG/Messenger/voice. Transporte sempre via `resolveTransport()`. |
| R4 | **Dois engines de embedding (bug silencioso de ranking)** | `text-embedding-3-small@768` (truncado) ≠ Gemini@768 — mesma dimensão, espaço vetorial diferente; `search-products.embedQueryAuto` default OpenAI / fallback Gemini | **Gemini para ingest E query**; **remover o fallback cruzado** em `embedQueryAuto`; **invalidar `embedding-cache` na troca**. FlowCRM nem tem `OPENAI_API_KEY`. |
| R5 | **`app_settings` singleton (`id=1`)** — vazamento cross-tenant | todo `.eq('id',1)` em `quote-engine`/`search-products` vaza entre orgs | **[RESOLVIDO]** Dissolver em `org_commercial_settings(org_id)` + `whatsapp_ai_config`; **auditar todo `.eq('id',1)`** antes do go-live multi-tenant. |
| R6 | **Posse do webhook Evolution** — dois webhooks na mesma instância quebram um | SDR e FlowCRM ambos enviam `evolution-webhook` | **Branch único** no webhook do FlowCRM por `whatsapp_ai_config.is_active` — nunca rodar dois. |
| R7 | **Segredos em texto plano** | `whatsapp_instances.api_key`, `whatsapp_instance_secrets`, `org_secrets`, `integration_configs`, `google_oauth_tokens` sem Vault | Adotar AES-GCM (`_shared/crypto.ts`); **`ENCRYPTION_KEY` antes do 1º WABA real** (se cifrar com service-role e ela rotacionar, tokens viram irrecuperáveis). Tokens só decifrados **dentro** das edges. |
| R8 | **Lock-in Gemini / "Claude no README, Gemini no código"** | 45× `LOVABLE_API_KEY` vs 1× `api.anthropic.com`; `whatsapp_ai_config.model` default `claude-sonnet-4` **gravado e ignorado** | Definir Gemini como default explícito; **respeitar `whatsapp_ai_config.model`** (não hardcode); BYOK multi-provider como P1 (#15/#10) para reduzir lock-in. |
| R9 | **Billing ausente** | `organizations.plan` é só rótulo; sem Stripe/metering; "billing" só em RBAC | Não abrir multi-tenant externo sem billing+quota. Semear na Fase 3 (cap de custo LLM, Garimpo-1 #4), fechar na Fase 4. |
| R10 | **`config.toml` incompleto (webhooks)** | só `evolution-webhook`/`validate-evolution-key`/`typeflow-submit` têm `verify_jwt=false`; `meta-webhook`/`inbound-webhook`/`twilio-voice-webhook`/`public-api` não declarados | Padronizar `[functions.<nome>] verify_jwt=false` ao criar cada webhook externo; verificar no deploy Lovable. |
| R11 | **RBAC não-enforced** | `role_permissions` sem policy que a consulte; zero `usePermission` no front | Se Zernio precisar de permissão fina ("member não dispara campanha"), criar hook `usePermission` **E** espelhar na RLS/edge — não confiar só na UI. |
| R12 | **Validação de comprovante PIX por visão** depende de modelo com visão | SDR usa `gpt-4o-mini`; FlowCRM é Gemini-only | Repontar para `google/gemini` com visão **ou** desabilitar `payment_required` por org. |
| R13 | **xyflow/flow-executor com RLS aberta** (`USING(true)`) na origem | whatsapp-flow não tem auth | Hardening multi-tenant por `org_id` **antes** de qualquer uso (é por isso que #5 é P2/épico). |
| R14 | **Lock-in / ponto único de falha no Zernio** — TODA a mensageria (WhatsApp+IG+Messenger+…) passa a depender de **um** fornecedor único e **novo** | Zernio substitui Evolution+Cloud API+Meta; produto recente (uptime 99.97% *anunciado*, sem histórico longo) | Manter `EvolutionTransport`/`MetaCloudTransport` como **fallback** atrás de `_shared/transport.ts` durante a transição; SLA/contrato antes de migrar produção; monitorar disponibilidade e custo/conversa. |
| R15 | **Webhook do Zernio: assinatura a confirmar + migração de números** | doc pública não detalha HMAC do webhook; números já em Evolution precisam reconectar via Embedded Signup | Confirmar/validar o esquema de assinatura na doc do Zernio antes de expor o webhook; planejar re-onboarding dos números Evolution → Zernio (janela de corte por org). |

---

## 7. Quick wins vs apostas grandes

### Quick wins (dá pra fazer já — P, alto valor/esforço, rodam sobre dados existentes)
- **Fireflies-import** (Garimpo-2 #2): uma edge já escrita + chave no Vault + dedup; captura calls **off-CRM** (Zoom/Meet/Teams) que o Daily.co não pega. Pluga no pipeline de atas existente.
- **Busca FTS+Q&A sobre reuniões** (Garimpo-2 #3): `fts tsvector`+GIN (migration trivial) + `ask-meetings`. Honesto: é full-text PT + LLM, **não** vetorial.
- **Anonimização LGPD** (Garimpo-1 #1): função pura `anonymize.server.ts` (com testes), copiar-colar nos pontos de ingestão/transcrição. **Pré-requisito** de mandar conversa real para LLM.
- **Spintax** (Garimpo-1 #6) + **CSV-mapper por IA** (Garimpo-1 #7): funções pequenas, transversais, entram no broadcast e no import.
- **Cap de custo LLM** (Garimpo-1 #4): ~78 linhas + 1 tabela; guard-rail que vira semente de billing.
- **Ligar o motor de automação órfão** (`process-automation`): já tem `move_deal_stage`/`assign_owner` prontos, 0 invocações — basta um gatilho.
- **Kanban auto via trigger SQL** (P0-B): `tg_quote_to_deal_stage` é **S**; síncrono, atômico, à prova de service-role.

### Apostas grandes (projeto longo — L/G, dependências fortes, hardening)
- **Agente SDR conversacional** (P0-A): pipeline inteira de filas + reescrita lean do orquestrador (4533→~700 ln) + multimodal + branch no webhook. É o maior bloco (**L**) e o maior diferencial.
- **Disparo oficial + broadcast robusto** (P0-C): exige `meta_connections` cifrado, template aprovado, transporte e webhook HMAC — cadeia de dependências (**G**).
- **Catálogo + busca híbrida** (P0-A): pgvector HNSW + pg_trgm + tsvector pt-BR + RRF, 100% net-new (**M**), com o **bug de embedding** (R4) como armadilha silenciosa.
- **Bloco DNA de vendas** (Garimpo-1 #2→#3): motor de objeções/antipadrões + export JSONL fine-tune; o ativo mais diferenciado, mas precisa de substrato conversa→vendedor→outcome (**M-G**).
- **RFV** (Garimpo-2 #1): alto valor **se** o cliente tem recompra; exige decidir o que é "transação" num CRM de vendas (won-deal vs faturamento) — maior valor potencial **e** maior risco de fit.
- **Motor de flows conversacionais xyflow** (Garimpo-1 #5): substrato no-code do SDR multi-turno, mas é épico próprio + hardening de RLS aberta (**G**, P2).
- **Billing/quotas** (Fase 4): pré-condição para vender Zernio como SaaS multi-tenant externo, não só template.

---

*Fim do blueprint. Decisões marcadas **[RESOLVIDO]** consolidam as quatro divergências entre os 5 documentos-fonte: (1) camada de transporte única em `_shared/transport.ts` keyed off `whatsapp_instances.provider_type`; (2) `whatsapp_*` como stack canônico; (3) `meta_connections` como lar das credenciais WABA + `templates` (guru) sobre `meta_templates`; (4) dissolução do singleton `app_settings`.*
