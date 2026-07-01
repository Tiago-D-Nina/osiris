# Zernio — Plano de Build

> **Documento de execução/estrutura.** Complementar — **não substitui** o blueprint de arquitetura `ZERNIO_CONVERGENCE_MAP.md` (verdade de arquitetura, decisões `[RESOLVIDO]`, override §0.0, registro de riscos §6). Aqui está o *como construir*: árvore de módulos, matriz de proveniência, esboço de dados/integração, backlog por fase, ordem de execução e gates.
> **Regra de leitura:** onde este doc e o blueprint divergirem sobre *transporte*, vence **§0.0** do blueprint (Zernio primário). Onde divergirem sobre *colunas reais de tabela*, vence o schema verificado do FlowCRM (§4 aqui). Racional de arquitetura *não é repetido* — citado por seção.

---

## 1. Sumário executivo

**Zernio** é um CRM de vendas conversacional multi-tenant que unifica prospecção, atendimento omnichannel, orçamento assistido por IA e disparo oficial de mensagens sobre uma **única camada de transporte de mensageria (zernio.com)** que substitui Evolution API + WhatsApp Cloud API oficial + integração Meta por um endpoint REST (`https://zernio.com/api/v1`, `Authorization: Bearer sk_<64hex>`, Embedded Signup de 1 clique, 15+ canais). O produto se constrói **sobre o FlowCRM** (`flowcrm-remix-20-04`: 64 edge functions, ~104 tabelas, RBAC `owner/admin/member`, RLS por `profiles.org_id`), reaproveitando o que já existe e portando o que falta dos demais projetos do portfólio Viver de IA. O diferencial competitivo é um **agente SDR conversacional** que atende o cliente no WhatsApp, consulta catálogo por busca híbrida, monta orçamento com aprovação humana (HITL) e move o negócio no Kanban automaticamente.

**Os 5 pilares:**

1. **Base FlowCRM** — CRM, propostas/contratos, reuniões, roleplay/livecoach, automações, email; fundação de tenancy/RBAC/RLS mantida e reforçada.
2. **Agente SDR conversacional** — orquestrador *lean* (`sdr-agent`, ~600–800 ln reimplementadas do `nina-orchestrator` de 4533 ln) com loop de tool-calling, guards determinísticos de intenção e outbound via `resolveTransport()`.
3. **Kanban automático por IA** — trigger de banco `tg_quote_to_deal_stage` (orçamento → 1 negócio) + edge `zernio-deal-autopilot` (auto-move por IA com auditoria), religando o motor órfão `process-automation`.
4. **Transporte Zernio** — `_shared/transport.ts` com `ZernioTransport` **primário** (`provider_type` default `'zernio'`); Evolution/MetaCloud = legado de migração/fallback.
5. **Garimpo do portfólio** — DNA de vendas + export fine-tune, RFV+churn, busca/Q&A de reuniões (Fireflies+FTS), cap de custo LLM (semente de billing), BYOK multi-provider, flows no-code.

---

## 2. Estrutura de funcionalidades — árvore de módulos (o produto como ele É)

> **Convenções globais (não repetidas por módulo):** tenancy por `profiles.org_id`; RBAC `owner/admin/member`; RLS `user_belongs_to_org`/`has_role` (3 args) em toda tabela; IA via `_shared/ai-gateway.ts` (Gemini default); mensageria via `_shared/transport.ts` (`provider_type` default `'zernio'`).
> **Status:** **[EXISTE]** pronto no FlowCRM · **[EVOLUIR]** existe mas muda · **[PORTAR]** vem de outro projeto do portfólio · **[NOVO]** net-new. A *proveniência* (de qual projeto) vive só na §3; aqui a descrição é o produto operando.
> Fontes de fidelidade: rotas reais em `src/App.tsx`; agrupamento real em `src/components/layout/AppSidebar.tsx`.

```
A. CRM Core ............ Contatos · Empresas · Negócios+Pipeline · Atividades/Tarefas · Prospecção · Lead Scoring · Metas · Em Risco · Dashboard
B. Comercial ........... Catálogo+Busca híbrida · Orçamentos (HITL) · Agente SDR conversacional
C. Mensageria Zernio ... Conexão Zernio · Inbox omnichannel · Grupos · Resumos IA · Atendimento · Helpdesk · Broadcast · Templates
D. Inteligência ........ DNA de vendas · Roleplay · LiveCoach · Playbooks · Forecast · RFV
E. Reuniões & Conteúdo . Reuniões/Atas · TypeFlow
F. Propostas & Contratos Propostas /p/:slug · Contratos /c/:slug
G. Automação & no-code . Automações (motor) · Kanban autopilot · Email seq/templates · Flows conversacionais
H. Plataforma .......... Auth/RBAC/Org · Config comercial · Integrações · Segurança/segredos · Billing · API pública/MCP
```

### A) CRM Core
| Módulo | Status | Rotas | Faz | Telas | Edges | Tabelas | Canal |
|---|---|---|---|---|---|---|---|
| A1 Contatos & Empresas | [EXISTE] | `/contacts` `/companies` | Cadastro central de pessoas/orgs; tags, campos custom, vínculo a negócios/conversas; SDR faz upsert por `phone`+`org_id` | `Contacts.tsx` `Companies.tsx` | — (CRUD Supabase) | `contacts` `contact_tags` `companies` `tags` `custom_field_definitions` | — |
| A2 Negócios & Pipeline | [EXISTE] | `/deals` `/deals/:id` | Funil Kanban (@dnd-kit), qualificação BANT (`qualification` jsonb), win-probability; card carrega `deals.quote_id` | `Deals.tsx`/`DealsKanban.tsx` `DealDetail.tsx` | `ai-insights` `ai-sales-manager` | `deals`(+`quote_id`) `deal_tags` `pipelines` `pipeline_stages` `loss_reasons` | — |
| A3 Atividades & Tarefas | [EXISTE] | `/activities` `/tasks` | Timeline de interações + tarefas/follow-ups por contato/negócio/responsável | `Activities.tsx` `Tasks.tsx` | — | `activities` | — |
| A4 Prospecção B2B | [EXISTE] | `/prospecting` | Busca/enriquecimento de leads B2B, validação de WhatsApp, conversão em contato/negócio | `Prospecting.tsx` | `prospecting-search` `prospecting-convert` `prospecting-validate-whatsapp` | `prospecting_leads` `prospecting_searches` | WhatsApp (validação) |
| A5 Lead Scoring | [EXISTE] | `/lead-scoring` | Regras de pontuação e histórico de score por contato | `LeadScoring.tsx` | — | `lead_scoring_rules` `lead_score_history` | — |
| A6 Metas de vendas | [EXISTE] | `/sales-goals` | Metas por equipe/vendedor/período | `SalesGoals.tsx` | — | `sales_goals` `segments` | — |
| A7 Negócios em Risco | [EXISTE] | painel `AtRiskPanel` (sem rota) | Detecta negócios parados/em risco por regra; base do gatilho do autopilot (G2) | `crm/AtRiskPanel.tsx` | — | `risk_rules` `deals` | — |
| A8 Dashboard & Relatórios | [EXISTE] | `/dashboard` `/reports` | Visão consolidada de pipeline/atividades/KPIs (org-scoped) | `Dashboard.tsx` `Reports.tsx` | `ai-insights` | agrega `deals`/`activities`/`sales_goals`; view `dashboard_metrics` reescrita org-scoped | — |

### B) Comercial
| Módulo | Status | Rotas | Faz | Telas | Edges | Tabelas | Canal |
|---|---|---|---|---|---|---|---|
| B1 Catálogo + Busca híbrida | [PORTAR] | `/catalogo` `/catalogo/sinonimos` `/catalogo/estoque` | Catálogo por org; busca híbrida (pgvector HNSW + BM25 pt-BR + trigram, fusão RRF k=60) + expansão por sinônimos; estoque com consumo atômico. Substrato do SDR | `Catalogo.tsx` `Sinonimos.tsx` `Estoque.tsx` | `search-products` `generate-product-embeddings` `csv-catalog-ingest` | `products` `product_search_index` `product_synonyms` `catalog_uploads` `stock_movements`; RPCs `hybrid_search_products_v2`/`expand_query_with_synonyms` (`p_org_id`) | — |
| B2 Orçamentos (HITL) | [PORTAR] | `/orcamentos` `/orcamentos/:id` | Geração/cálculo (imposto/frete/validade), aprovação humana (auto/supervised), PDF; numeração per-org; cada orçamento gera/atualiza negócio (trigger G2) | `Orcamentos.tsx` `OrcamentoDetail.tsx` | `quote-engine` `generate-quote-pdf` | `quotes` `quote_items` `quote_approvals` `org_commercial_settings` | WhatsApp (envio do PDF/link) |
| B3 Agente SDR conversacional | [NOVO] | `/sdr` | Agente autônomo: entende intenção, busca catálogo, monta orçamento, gera PDF, progride o negócio; guards determinísticos compra/pagamento; loop tool-calling multi-turno; config por org | `SdrAgent.tsx` | `sdr-agent` `trigger-sdr-agent` `message-grouper`; dispatch p/ `quote-engine`/`search-products` | `whatsapp_ai_config`(scaffold→consumida) `whatsapp_conversations`/`whatsapp_messages`; filas org-scoped | WhatsApp inbound via webhook Zernio; outbound `resolveTransport()`; cross-channel possível |

### C) Mensageria Zernio
| Módulo | Status | Rotas | Faz | Telas | Edges | Tabelas | Canal |
|---|---|---|---|---|---|---|---|
| C0 Conexão Zernio (transporte) | [EVOLUIR] | `/whatsapp` `/settings/integrations` | Conecta números/canais por Embedded Signup 1-clique (sem Meta developer app); expõe status; é a camada `_shared/transport.ts` de todo envio | `WhatsApp.tsx` aba `Integrations.tsx` | `_shared/transport.ts` (`resolveTransport`, `ZernioTransport` primário); `evolution-instances`/`evolution-webhook` (legado) | `whatsapp_instances`(`provider_type` default `'zernio'`) `zernio_connections`(NOVO) + secret `ZERNIO_API_KEY` | Todos (15+) |
| C1 Inbox omnichannel | [EVOLUIR] | `/omnichannel` `/omnichannel/:tab` | Caixa unificada de todos os canais; atribuição/transferência/resolução/envio; **1 webhook Zernio** (inbound+status+read) roteia p/ agente ou humano | `Omnichannel.tsx` (`components/omni/*`) | `omni-send-message`(→`resolveTransport`) `assign-conversation` `transfer-conversation` `resolve-conversation` `classify-message-urgency`; `zernio-webhook`(← `inbound-webhook`/`meta-webhook`) | `channels` `omni_conversations` `omni_messages` `conversation_events` `conversation_transfers`; WhatsApp canônico em `whatsapp_conversations`/`whatsapp_messages` | Todos (15+) |
| C2 WhatsApp — Grupos & Alertas | [EXISTE] | `/whatsapp/groups` | Monitora chats de grupo, classifica, sugere respostas, alerta por regra | `WhatsAppGroups.tsx` | `classify-group-message` `suggest-group-reply` `group-analytics` `whatsapp-urgency-alert` | `whatsapp_group_settings` `whatsapp_group_alerts` `whatsapp_group_suggestions` `whatsapp_message_classifications` `whatsapp_quick_actions` | WhatsApp (`GET /whatsapp/list-whatsapp-group-chats`) |
| C3 Resumos de conversa IA | [EXISTE] | `/whatsapp/summaries` | Resumos automáticos de conversas para leitura rápida | `WhatsAppSummaries.tsx` | `generate-conversation-summary` | `conversation_summaries` | WhatsApp |
| C4 Atendimento (fila humana) | [EXISTE] | `/attendance` | Painel de atendimento humano; atribuição e status de agente | `Attendance.tsx` | `assign-conversation` `agent-heartbeat` `agent-status` | `agent_status` `agent_instance_assignments` | Todos (inbox omni) |
| C5 Helpdesk (tickets) | [EXISTE] | `/helpdesk` | Tickets com categorização/priorização IA, SLA, respostas sugeridas, KB | `Helpdesk.tsx` | `create-ticket` `send-ticket-reply` `suggest-ticket-reply` `classify-ticket-priority` `sla-monitor` | `tickets` `ticket_messages` `ticket_events` `ticket_categories` `ticket_kb_suggestions` `kb_articles` | WhatsApp/email/omni como origem |
| C6 Broadcast / Disparo oficial | [EVOLUIR] | `/omnichannel`(aba Campanhas) `/broadcasts` | Disparo em massa robusto (lote, lock atômico, jitter, spintax, perfis de aquecimento) com templates aprovados via endpoint Zernio; fora da janela 24h exige template | `components/omni/OmniCampaigns.tsx` + wizard | `broadcast-processor`(`POST /broadcasts/create-broadcast`); `campaign-dispatcher`(deprecado) | `broadcast_campaigns` `broadcast_recipients` `dispatch_profiles`; `campaigns`/`campaign_recipients`(legado); `message_events`(status/custo) | WhatsApp (100 dest/req) |
| C7 Templates de mensagem | [NOVO] | `/whatsapp/templates` `/whatsapp/templates/new` | CRUD de templates oficiais com wizard, preview de bolha, validação client-side (regex/limites/variáveis/spam words), copy por IA; submissão/sync/listagem via Zernio | wizard `Step*.tsx` + `preview/WhatsApp{Bubble,Buttons,Preview}.tsx` | Zernio (`GET /whatsapp/get-whatsapp-templates`, submissão/sync); `generate-templates-from-copy`; validação `lib/templateValidation.ts`/`spamWords.ts`/`metaLanguages.ts` | `templates` (espelho local: `validation_score`,`labels`,status) | WhatsApp (HSM) |

### D) Inteligência de vendas
| Módulo | Status | Rotas | Faz | Telas | Edges | Tabelas | Canal |
|---|---|---|---|---|---|---|---|
| D1 DNA de vendas | [PORTAR] | `/dna-vendas` | Extrai "DNA" comercial do acervo: objeções+win-rate, antipadrões (n-gram+lift), score/vendedor; exporta dataset fine-tune (JSONL OpenAI/Gemini). Opera sobre conversas anonimizadas (LGPD) | `DnaVendas.tsx` `DnaExport.tsx` | motor DNA (org-aware); `anonymize.server.ts`; export fine-tune; fila `claim_pending_jobs` | `dna_*`/`conversation_analyses`/`sales_objections`/`sales_antipatterns`/`seller_scores` (NOVO); reusa `whatsapp_messages`/`omni_messages`/`conversation_summaries` | Todos (histórico cross-channel) |
| D2 Roleplay IA | [EXISTE] | `/roleplay` `/roleplay/session/:id` | Simulações de venda por IA com cenários/trilhas/recompensas/stats | `Roleplay.tsx` `RoleplaySession.tsx` | `roleplay-chat` | `roleplay_scenarios` `roleplay_sessions` `roleplay_tracks` `roleplay_rewards` `roleplay_user_stats` | — |
| D3 LiveCoach (voz) | [EXISTE] | `/livecoach` `/livecoach/:id` | Coaching em tempo real sobre chamadas de voz: transcrição, dicas ao vivo, score | `LiveCoach.tsx` `LiveCoachSession.tsx` | `livecoach-transcribe` `livecoach-analyze` `livecoach-score` `elevenlabs-agent-token` | `livecoach_sessions` `livecoach_transcripts` `livecoach_tips` `livecoach_playbooks` | — |
| D4 Playbooks | [EXISTE] | `/playbook` `/playbook/:id` | Biblioteca de playbooks/scripts + análise de objeções a partir de reuniões | `Playbook.tsx` `PlaybookDetail.tsx` | `playbook-generate` `playbook-analyze-meeting` | `playbooks` `playbook_analyses` `playbook_objections` `playbook_scripts` | — |
| D5 Forecast | [EXISTE] | `/forecast` | Previsão de fechamento e diagnóstico de pipeline por IA | `Forecast.tsx` | `forecast-diagnose` | agrega `deals`/`pipeline_stages` | — |
| D6 RFV | [PORTAR] | `/rfv` | Segmentação RFV (NTILE adaptativo, 11 segmentos) sobre transações; churn por IA; campanha por segmento | `Rfv.tsx` `RfvSegments.tsx` | `calculate_rfv`(RPC) `analyze-churn` `generate-campaign` | `rfv_scores`/segmentos (NOVO); reusa `deals` como transação | WhatsApp (campanha → broadcast C6) |

### E) Reuniões & Conteúdo
| Módulo | Status | Rotas | Faz | Telas | Edges | Tabelas | Canal |
|---|---|---|---|---|---|---|---|
| E1 Reuniões & Atas | [EXISTE] (+Fireflies [PORTAR]) | `/meetings` `/meetings/:id` | Gravação/transcrição, atas por IA (geração+aprovação), action items, busca FTS pt-BR + Q&A; importa calls off-CRM via Fireflies | `Meetings.tsx` `MeetingDetail.tsx` | `meeting-transcribe` `meeting-generate-minutes` `meeting-approve-minutes` `meeting-invite` `daily-rooms`; `import-fireflies`+`ask-meetings` | `meetings` `meeting_minutes` `meeting_participants` `meeting_transcripts` `meeting_action_links` | — |
| E2 TypeFlow | [EXISTE] | `/typeflow` público `/f/:slug` | Construtor de formulários/quizzes (A/B), submissões, entrada de leads | `TypeFlow.tsx` `TypeFlowPublic.tsx` | `typeflow-submit` | `typeflow_flows` `typeflow_submissions` `typeflow_variants` | — |

### F) Propostas & Contratos
| Módulo | Status | Rotas | Faz | Telas | Edges | Tabelas | Canal |
|---|---|---|---|---|---|---|---|
| F1 Propostas | [EXISTE] | `/proposals` `/proposals/:id` público `/p/:slug` | Proposta por IA a partir de briefing; link público com tracking por seção ("hot zones"), insights, follow-up multicanal | `Proposals.tsx` `ProposalDetail.tsx` `ProposalPublic.tsx` | `proposal-generate-ai` `proposal-public-get` `proposal-track-event` `tracking` | `proposals` `proposal_events` `proposal_views` `proposal_section_views` `proposal_followups` `proposal_templates` `tracking_events` | WhatsApp (follow-up/entrega) |
| F2 Contratos & Assinatura | [EXISTE] | `/contracts` `/contracts/:id` público `/c/:slug` | Geração/envio/assinatura pública/PDF com trilha de eventos | `Contracts.tsx` `ContractDetail.tsx` `ContractPublicSign.tsx` | `contract-render-pdf` `contract-send` `contract-sign` `contract-public-get` | `contracts` `contract_events` `contract_signatures` `contract_templates` | WhatsApp (link de assinatura, opcional) |

### G) Automação & no-code
| Módulo | Status | Rotas | Faz | Telas | Edges | Tabelas | Canal |
|---|---|---|---|---|---|---|---|
| G1 Automações (motor) | [EVOLUIR] | `/automations` | Regras trigger→condições→ações (`move_deal_stage`,`assign_owner`,`create_task`,`create_note`,`send_whatsapp`) por gatilho de banco/cron; envio via `resolveTransport()` | `Automations.tsx` | `process-automation` (hoje órfão → ligado via trigger/cron) | `automations` `automation_logs` | WhatsApp (ação `send_whatsapp`) |
| G2 Kanban autopilot | [NOVO] | opera `/deals`; config em `/sdr` | Trigger cria/atualiza 1 negócio por orçamento e mapeia `quote_status→stage_id` por org; edge de IA sugere/aplica movimento com auditoria/explicabilidade | config em `SdrAgent.tsx`; cards em `DealsKanban.tsx` | `tg_quote_to_deal_stage`(trigger SQL) `zernio-deal-autopilot`(`callAiJson`, reusa `move_deal_stage`) | `deals.quote_id`(NOVO) `whatsapp_ai_config.quote_stage_map`(NOVO) `automation_logs`/`audit_logs` | WhatsApp (contexto alimenta auto-move) |
| G3 Email — Caixa/Templates/Sequências | [EXISTE] | `/inbox` `/email-templates` `/email-sequences` | Inbox Gmail/IMAP, templates, sequências de cadência, assinatura por IA | `Inbox.tsx` `EmailTemplates.tsx` `EmailSequences.tsx` | `ai-email` `email-inbound-webhook` `gmail-initial-sync` | `emails` `email_connections` `email_templates` `email_sequences` `email_sequence_steps` `email_sequence_enrollments` `email_signatures` `google_oauth_tokens` | — |
| G4 Flows conversacionais no-code | [PORTAR] | `/flows` `/flows/:id` | Construtor visual (xyflow) multi-turno (`wait_for_reply`), substrato no-code do atendimento/SDR. Requer hardening RLS por org antes de uso real | `Flows.tsx` (canvas xyflow) | `flow-executor` (org-aware) | `flows`/`flow_nodes`/`flow_edges` (org-scoped) | Todos (inbox omni) |

### H) Plataforma
| Módulo | Status | Rotas | Faz | Telas | Edges | Tabelas | Canal |
|---|---|---|---|---|---|---|---|
| H1 Auth / RBAC / Org | [EVOLUIR] | `/team` `/setup` `/` `/reset-password` | Multi-tenant por `org_id`, papéis owner/admin/member, convites, bootstrap; signup entra **por convite** (não na 1ª org) | `Team.tsx` `Setup.tsx` `Login.tsx` `ResetPassword.tsx` | `invite-member` (`create_organization_for_user`/`bootstrap_org_owner`) | `organizations` `profiles`(`org_id`=verdade) `user_roles` `role_permissions` `invitations` `teams` `team_members` `onboarding_progress` | — |
| H2 Config & Config comercial | [EXISTE] / `org_commercial_settings` [NOVO] | `/settings` | Preferências da org + config comercial per-org (validade/imposto/frete/PIX/dados da empresa) — dissolve o singleton `app_settings (id=1)` | `Settings.tsx` | — | `notification_preferences` `org_commercial_settings`(NOVO) | — |
| H3 Integrações | [EVOLUIR] | `/settings/integrations` | Central: Zernio (mensageria), Slack, Google Calendar, Fireflies, IA BYOK | `Integrations.tsx` | `slack-connect` `slack-send-test` `validate-evolution-key` `validate-anthropic-key` `validate-resend-key`; `sync-google-calendar`/`import-fireflies` | `integration_configs` `webhooks` | Conecta 15+ canais (embedded signup) |
| H4 Segurança & Segredos | [EVOLUIR] | `/settings/security` | Segredos da org com cifra AES-GCM (`ENCRYPTION_KEY`), decifrados só nas edges; chaves de API, tokens de canal e `ZERNIO_API_KEY` | `SecuritySettings.tsx` | `_shared/crypto.ts` `store-api-key`(cifrado) | `org_secrets` `api_keys` `whatsapp_instance_secrets` `integration_configs` `audit_logs` | Guarda `ZERNIO_API_KEY` por org |
| H5 Billing & Quotas | [NOVO] | `/settings/billing` | Planos, metering e limites por org (custo LLM e disparo); cap que bloqueia + alerta; semeado pelo cap de custo LLM | `Billing.tsx` | `stripe-*`/metering; `llm-cost.server.ts` | `llm_usage`; tabelas de plano/uso; `organizations.plan` | Consome custo/conversa do webhook Zernio |
| H6 API pública & MCP | [EVOLUIR] | `public-api` (Bearer `fc_xxx`); MCP server | API REST pública do tenant + MCP expondo capacidades do CRM/mensageria como ferramentas para agentes | docs/chaves em `Integrations.tsx` | `public-api` `inbound-webhook` `tracking` | `api_keys` `webhooks` | MCP server Zernio complementa mensageria |

---

## 3. Matriz de match das plataformas (feature → fonte → ação → artefatos → destino → canal → prior. → esf.)

> "O que faz" está na §2 (não repetido). Aqui: **de onde vem** e **como entra**. Base = FlowCRM. Transporte canônico = Zernio. Esforço P/M/G. P0-A=agente SDR · P0-B=kanban auto · P0-C=disparo/templates via Zernio.

| # | Funcionalidade | Fonte | Ação | Artefatos-fonte (arquivos/funções/tabelas reais) | Destino no FlowCRM | Canal | Prior. | Esf. |
|---|---|---|---|---|---|---|---|---|
| 1 | Camada de transporte provider-agnostic | infra (Pilar A+C) | NOVO | interface `WhatsAppTransport`, `resolveTransport()`, `ZernioTransport`(primário, base `zernio.com/api/v1`, Bearer `sk_`), `EvolutionTransport`/`MetaCloudTransport`(fallback) | `_shared/transport.ts`; `whatsapp_instances.provider_type` default `'zernio'`; call-sites `omni-send-message`(:36-60), `campaign-dispatcher`, `process-automation` | Todos | P0 | M |
| 2 | Conexão Zernio 1-clique (Embedded Signup) + credenciais | Zernio (novo); substitui `meta_connections` | NOVO | `getConnectUrl()`/`POST /connect/connect-whatsapp-credentials`; secret `ZERNIO_API_KEY` por org | `zernio_connections(org_id, zernio_account_id, phone_number_id, channel, is_active)`; UI "Conectar Zernio" | Todos | P0 | P |
| 3 | Webhook único Zernio (inbound+status+read) → roteamento SDR vs humano | Zernio + `evolution-webhook`(branch) | NOVO/REUSAR | webhook único todos-canais; branch por `whatsapp_ai_config.is_active`+`working_hours`; **assinatura A CONFIRMAR (R15)** | `zernio-webhook`(`verify_jwt=false`); enfileira p/ `sdr-agent` OU `assign-conversation`/`classify-message-urgency` | Todos | P0 | M |
| 4 | **[P0-A] Agente SDR (orquestrador lean, loop tool-calling)** | remix-of-nina-or-amenteira | PORTAR (reimplementar lean) | `nina-orchestrator/index.ts`(4533 ln → `sdr-agent` ~600-800); loop fan-out+multi-turn (~l.3608); `QUOTE_TOOL_NAMES` dispatch; guards `BUY_INTENT`/`PAY_INTENT`/`PROMISE_PATTERN`(~l.3744); `aiTarget`/`aiFetch`(~l.34) | `sdr-agent`; lê `whatsapp_ai_config` (`system_prompt`/`model`/`max_ai_turns`/`working_hours`); outbound via `resolveTransport()` | WhatsApp→multi | P0 | G |
| 5 | Catálogo + busca híbrida (HNSW + pg_trgm + tsvector pt-BR + RRF) | remix-of-nina-or-amenteira | PORTAR/NOVO | `search-products/index.ts`(fixar `embedQueryAuto`→Gemini-only, R4); `generate-product-embeddings`; `csv-catalog-ingest`; RPCs `hybrid_search_products_v2`,`expand_query_with_synonyms` | `products`/`product_search_index`/`product_synonyms`/`catalog_uploads`(+org_id, RLS); RPCs +`p_org_id`; extensões vector/pg_trgm; bucket `catalog-uploads` | — | P0 | M |
| 6 | Motor de orçamento (CRUD por action) | remix-of-nina-or-amenteira | PORTAR (+org_id, sem singleton) | `quote-engine/index.ts`(ensure_draft/add_item/…/finalize/approve/reject/send); `_shared/quote-math.ts`(+`quote-math.test.ts`, 16 `Deno.test`) | `quotes`/`quote_items`/`quote_approvals`/`stock_movements`(+org_id); `next_quote_number` per-org; `consume_stock_atomic` | — | P0 | M |
| 7 | Geração de PDF de orçamento | remix-of-nina-or-amenteira | PORTAR | `generate-quote-pdf/index.ts`(pdf-lib) | `generate-quote-pdf`; bucket `quote-pdfs`; signed URL 7d | — | P0 | P |
| 8 | HITL orçamento (fila aprovar/rejeitar/enviar) + config comercial per-org | remix-of-nina-or-amenteira | PORTAR + NOVO | modos auto/supervised; `quote_approvals`; `dashboard_metrics` view (recriar org-scoped) | `/orcamentos`(fila por status); `org_commercial_settings(org_id: hitl_mode, default_validity_days, default_tax_pct, pix_*, company_*)` | — | P0 | M |
| 9 | Substrato inbound (filas + agrupamento) | remix-of-nina-or-amenteira | PORTAR (+org_id, claim por org) | `message-grouper`; `trigger-nina-orchestrator`→`trigger-sdr-agent`; filas `message_grouping_queue`/`nina_processing_queue`/`send_queue` | edges + filas org-scoped (**`sdr_processing_queue`** ← rename de `nina_processing_queue`); cron de claim | Todos | P0 | M |
| 10 | **[P0-B] Kanban auto — progressão por orçamento (trigger DB)** | SDR (`tg_quote_to_lead_stage`) adaptado | NOVO | `tg_quote_to_deal_stage()` AFTER INSERT/UPDATE `quotes.status` (SECURITY DEFINER, idempotente); 1 deal por quote | `deals.quote_id`(FK), `whatsapp_ai_config.quote_stage_map jsonb`; escreve `deals.stage_id`/`status`; `DealsKanban.tsx` | — | P0 | P |
| 11 | **[P0-B] Kanban auto — auto-move por IA (liga motor órfão)** | SDR + `process-automation`(órfão) | NOVO + REUSAR | reutiliza action `move_deal_stage`(:185-200, 0 invocações); `callAiJson` schema `{suggested_stage_id, confidence, reason}` | `zernio-deal-autopilot`; gatilho trigger/`pg_cron`; auditoria `automation_logs`/`audit_logs` | — | P0 | M |
| 12 | **[P0-C] Templates oficiais (submissão/aprovação via Zernio) + validação/wizard/preview** | meta-template-guru (+whatsapp-flow) via Zernio | NOVO(via Zernio) + PORTAR(UX) | Zernio `GET /whatsapp/get-whatsapp-templates`; PORTAR local `templateValidation.ts`(332 ln)/`spamWords.ts`/`metaLanguages.ts`, wizard `Step*.tsx`, `WhatsApp{Bubble,Buttons,Preview}.tsx`; `generate-templates-from-copy` | `/whatsapp/templates/new`; espelho `templates`(`validation_score`/`labels`); `sync-template-status`(cron 15min) | WhatsApp | P0 | M |
| 13 | **[P0-C] Disparo/broadcast oficial via Zernio** | whatsapp-flow (`broadcast-processor`) via Zernio | NOVO(via Zernio) + PORTAR(orquestração) | Zernio `POST /broadcasts/create-broadcast`(100/req); PORTAR local `broadcast-processor` lock `next_batch_at`(:39-104), `selfInvoke`(:407-409), jitter, cadência; `dispatch_profiles`(Conservador/Moderado/Agressivo) | broadcast via `resolveTransport()`/endpoint Zernio; `broadcast_campaigns`/`broadcast_recipients`/`dispatch_profiles`(+org_id); `OmniCampaigns.tsx` | WhatsApp | P0 | M |
| 14 | Cifra AES-GCM de segredos (fundação) | remix-of-whatsapp-api-analytics | PORTAR | `_shared/crypto.ts`(AES-GCM `base64(iv[12]||ct+tag)`); secret `ENCRYPTION_KEY`(32B) | cifrar `zernio_connections`/`org_secrets`/`whatsapp_instance_secrets` antes do 1º cadastro real (R7) | — | P0 | P |
| 15 | Webhook status/custo (`message_events`+pricing) | remix-of-whatsapp-api-analytics | PORTAR (p/ webhook Zernio) | `webhook/index.ts` `verifyHmac()`(:11-28, constant-time); `pricing_amount numeric(10,6)`; upsert `message_events` onConflict `(message_id,status)` | sobre webhook Zernio; `message_events`; casar `providerMessageId` do send | Todos | P0 | M |
| 16 | Anonimização LGPD de conversas/transcrições | treinamento-ia-de-vendas | PORTAR (com testes) | `anonymize.server.ts`(+test); mascara telefones, whitelist de vendedores | função pura nos pontos de ingestão (`zernio-webhook`, `meeting-transcribe`); pré-req de IA sobre conversa real | Todos | P1 | P |
| 17 | Extração de "DNA de vendas" (objeções+antipadrões+score) | treinamento-ia-de-vendas | PORTAR (motor) | `dna.server.ts`(`recalculateDna`); `dna_snapshots`/`dna_objections`/`objections`/`dna_antipatterns`/`seller_dna_scores`; `analyze-job.ts` | novas tabelas (+org_id); roda sobre `whatsapp_messages`/`omni_messages` + outcome de `deals` | — | P1 | M–G |
| 18 | Export fine-tune (system_prompt/few-shot/RAG/JSONL OpenAI/Gemini) | treinamento-ia-de-vendas | PORTAR (dep #17) | `exports/generators.server.ts`(6 formatos); `prompt_versions`/`playbook_snapshots` | módulo de export sobre DNA/conversas anonimizadas | — | P1 | M |
| 19 | Cap/governança de custo LLM (semente de billing) | treinamento-ia-de-vendas | PORTAR | `llm-cost.server.ts`(`chargeLlmCost`,`LlmCapHitError`); `llm_usage` | wrap em `_shared/ai-gateway.ts`; `llm_usage(+org_id)`; base do billing (Fase 4) | — | P1 | P–M |
| 20 | Spintax `{a\|b\|c}` | whatsapp-flow | PORTAR (pequeno) | `src/lib/spintax.ts`; `resolveSpintaxWithIndices` | lib client-side; broadcast/templates (#13) | WhatsApp | P1 | P |
| 21 | Mapeamento de colunas CSV por IA | whatsapp-flow | PORTAR | `ai-column-mapper/index.ts` | import de contatos/catálogo; via `_shared/ai-gateway.ts` | — | P1 | P |
| 22 | Fila durável de jobs c/ claim atômico | treinamento-ia-de-vendas | PORTAR (parcial) | RPC `claim_pending_jobs`; `*-job.ts`(lote 10/50); `analysis_jobs`/`quality_score_jobs`/… | infra p/ #17/#18/#29; tabelas de job (+org_id) | — | P1 | M |
| 23 | Multi-provider IA BYOK (Claude/OpenAI/Gemini) | analytics + rfv-studio | PORTAR (parcial) | analytics `ai_provider_config`/`test-ai-provider`; rfv `src/lib/anthropic.ts`, `ai-config`/`ai-key-set`/`ai-key-clear`/`ai-test` | estende `_shared/ai-gateway.ts` multi-provider; respeitar `whatsapp_ai_config.model`(R8); `ai_provider_config(+org_id)` cifrado | — | P1 | M |
| 24 | Motor RFV + 11 segmentos | rfv-studio-remix | PORTAR/NOVO | RPC `calculate_rfv`(NTILE); `segmentRules.ts`(11 seg); `segment_summary`; `transactions` | `rfv_scores`/segmentos (+org_id); **"transação"=won-deal? (decisão aberta)** | — | P1 | M |
| 25 | Importação de transcrições Fireflies (quick win) | remix-of-via-painel | PORTAR | `import-fireflies/index.ts`(GraphQL, dedup `google_calendar_event_id=fireflies_<id>`) | pluga no pipeline de atas; segredo `fireflies` | — | P1 | P–M |
| 26 | Busca FTS pt-BR + Q&A sobre reuniões | remix-of-via-painel | PORTAR | `meeting_minutes.fts tsvector(portuguese)`+GIN; `ask-meetings/index.ts`(FTS+LLM streaming) | coluna `fts`+índice; `ask-meetings`; rota `/reunioes/busca` | — | P1 | M |
| 27 | Motor de flows visual xyflow + executor (multi-turno) | whatsapp-flow | PORTAR (épico; RLS aberta na origem R13) | `flow-executor/index.ts`(771 ln); `flows`/`flow_nodes`/`flow_edges`/`flow_executions`/`flow_execution_logs`; `check-flow-timeouts`; `FlowEditor`+`@xyflow/react` | novas tabelas (+org_id, hardening RLS); substrato SDR no-code | Todos | P2 | G |
| 28 | TTS de áudio WhatsApp + perfis de voz | whatsapp-flow | PORTAR | `test-elevenlabs-tts`; `voice_profiles`; rotação mídia+TTS(:124-252) | `voice_profiles(+org_id)`; ElevenLabs | WhatsApp | P2 | P–M |
| 29 | Quality score de conversa + coach assíncrono de texto | treinamento-ia-de-vendas | PORTAR (parcial) | `quality-score-job.ts`; `coach-eval-job.ts`(`processCoachQueue`); `coach_evaluations` | dep #16/#22; roda sobre `whatsapp_messages` | — | P2 | M |
| 30 | Editor TipTap reescrita inline por IA | whatsapp-flow | PORTAR (parcial) | `tiptap/EditorAiButton`, `SlashRewriteCommand` | templates/propostas/email; via `_shared/ai-gateway.ts` | — | P2 | P–M |
| 31 | Dashboard analytics/custos/ROI WhatsApp oficial `GATED` | remix-of-whatsapp-api-analytics | PORTAR (após P0-C) | RPCs `get_overview_totals`/`get_costs_breakdown`; `sync-analytics`; hooks `use-*-metrics`; `templates_snapshot`/`pricing_snapshot` | dep `message_events`(#15) + envio via Zernio; RPCs/tabelas (+org_id); `/whatsapp/analytics` | WhatsApp | P2 | M–G |
| 32 | ROI por campanha (custo por resultado) `GATED` | remix-of-whatsapp-api-analytics | PORTAR (após P0-C) | RPC `get_roi_metrics`; `campaigns`; `campaign_templates` | dep #31; tabelas ROI (+org_id) | WhatsApp | P2 | M |
| 33 | Análise de churn com IA | rfv-studio-remix | PORTAR (parcial) | `analyze-churn/index.ts`(tool `emit_churn_insights`) | dep RFV(#24); via `_shared/ai-gateway.ts` | — | P2 | P–M |
| 34 | Geração de campanha por segmento RFV | rfv-studio-remix | PORTAR | `generate-campaign/index.ts`(`{subject, body, offer}`) | dep RFV(#24); senão redundante c/ `ai-email` | WhatsApp/Email | P2 | P |
| 35 | Sync Google Calendar via iCal | remix-of-via-painel | PORTAR | `sync-google-calendar/index.ts`(iCal) | reuniões; table-stakes | — | P2 | P |
| 36 | Wizard import CSV/XLSX c/ mapeamento | rfv-studio-remix | PORTAR (overlap) | `ImportWizard` | enabler RFV; overlap c/ import + #21 | — | P2 | P |
| 37 | Webhook idempotente de transações + tokens revogáveis | rfv-studio-remix | PORTAR (parcial) | `payments-webhook/index.ts`(zod, idempotente); `payment_webhook_tokens` | enabler RFV; overlap c/ `public-api`(Bearer `fc_`) | — | P2 | P |
| 38 | fecha+ templates visuais de proposta + "hot zones" | proposta-forge-ai | PORTAR (parcial/baixo) | templates Bold/Boutique/Minimal/Premium/Tech; `generate-insights` | refina `proposal-generate-ai`/`proposal_templates` existentes | — | P2 | P–M |
| 39 | `campaign-dispatcher` (disparo ingênuo) | FlowCRM | DEPRECAR | `campaign-dispatcher`; `campaigns`/`campaign_recipients` | substituído por broadcast Zernio (#13) | WhatsApp | P0 | P |
| 40 | `app_settings` singleton (`id=1`) do SDR | remix-of-nina-or-amenteira | DEPRECAR | `app_settings`(`.eq('id',1)` em `quote-engine`/`search-products`) — vaza cross-tenant (R5) | → `org_commercial_settings(org_id)` + `whatsapp_ai_config`; auditar todo `.eq('id',1)` | — | P0 | P |
| 41 | Evolution/MetaCloud como transporte primário | FlowCRM/guru | DEPRECAR (viram fallback) | `evolution-send-message`/`evolution-webhook`; `send-meta-message` | fallback atrás de `resolveTransport()`(R14); `provider_type` default `'zernio'` | WhatsApp | P0 | P |
| 42 | `meta_connections` (creds Meta/WABA) | guru/analytics/whatsapp-flow | DEPRECAR (substituída) | `meta_connections`(access_token/app_secret/HMAC) | → `zernio_connections` + `ZERNIO_API_KEY`; sem gerir token/app_secret Meta | WhatsApp | P0 | P |

### JÁ EXISTE NO FLOWCRM — NÃO TRAZER (não recontar como ganho)

| Funcionalidade | Já existe (artefatos reais) | Observação |
|---|---|---|
| Núcleo propostas/fecha+ (briefing→IA→`/p/:slug`→tracking→insights→follow-up) | `proposal-generate-ai`, `proposal-public-get`, `proposal-track-event`, `proposal_followups`; `proposals`/`proposal_templates`/`proposal_views`/`proposal_section_views` | só refinamento = #38; não reconstruir |
| Atas/transcrição de reuniões por IA | `meeting-transcribe`, `meeting-generate-minutes`, `meeting-approve-minutes`; `meeting_minutes`; Daily.co/ElevenLabs/Twilio | só Fireflies (#25) e FTS (#26) são deltas |
| Action items reunião → tarefas/Kanban | `meeting_action_links` | vínculo ata→Kanban é refinamento, não delta |
| Cliente Evolution (instância/QR/envio/mídia) | `evolution-instances`, `evolution-send-message`, `evolution-webhook`, `whatsapp-media` | agora legado de migração (#41); não reconstruir |
| Roleplay / LiveCoach de voz | `roleplay-chat`; `livecoach-*`; `roleplay_*`/`livecoach_*` | já nativo |
| Validação de nº WhatsApp / normalização BR | `prospecting-validate-whatsapp`; `normalizePhone`(`_shared/evolution.ts`) | NÃO trazer `validate-whatsapp-numbers` da whatsapp-flow |
| Automações trigger→cond→ações; email sequences/templates | `automations`, `process-automation`, `email_sequences`(+_steps/_enrollments), `email_templates` | motor existe (só órfão — ligar via #11); NÃO reimportar `followup-*` do Nina |
| Kanban @dnd-kit, RBAC, multi-tenant `org_id`, onboarding, PDF pdf-lib | `DealsKanban.tsx`; `user_belongs_to_org`/`has_role`/`get_user_org_id`; `OnboardingModal`; `contract-render-pdf` | fundação mantida — não reescrever |
| Notificações Slack | `slack-connect`, `slack-send-test` | overlap c/ G2 #7 — verificar, não duplicar |
| Copilots de vendas (Copilot/"Carlos") | `ai-copilot`, `ai-sales-manager`, `ai-insights`, `ai-email` | NÃO confundir com o agente SDR (#4): são single-shot streaming p/ operador, sem tool-calling/estado |
| OnboardIA (onboarding de RH) | hire-smooth-ride | FORA DE ESCOPO (People/RH) |

> **Anti-confusão:** `templateValidation.ts`/`spamWords.ts`/`submit-template` do meta-template-guru **NÃO** são "já existe" — são P0-C (#12, trazer).

---

## 4. Plano de dados & integração

> Base: FlowCRM. Fonte da org = `profiles.org_id`. **Helpers reais** (`consolidated_schema.sql:633-643`): `get_user_org_id(_user_id)`, `has_role(_user_id,_org_id,_role app_role)` **(3 args)**, `user_belongs_to_org(_user_id,_org_id)`. Enum real `app_role = ('owner','admin','member')` (`:12`).

### 4.0 Convenções aplicadas a TODA tabela nova/liftada (não repetir por tabela)

1. **`org_id UUID NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE`** + `CREATE INDEX ... (org_id)`.
2. **Padrão RLS 4-policy** (SELECT/INSERT/UPDATE/DELETE) via `user_belongs_to_org(auth.uid(), org_id)`; escrita privilegiada → `has_role(auth.uid(), org_id, 'admin')` (**3 args** — o Nina usa `has_role(uid,'admin')` de **2 args, INCOMPATÍVEL**).
3. **ARMADILHA CRÍTICA #1 — RLS permissiva combina por OR:** as tabelas liftadas do Nina (`products`, `product_search_index`, `product_synonyms`, `catalog_uploads`, `quotes`, `quote_items`, `quote_approvals`, `stock_movements`) e da whatsapp-flow (`broadcast_*`, `dispatch_profiles`) nascem com `FOR SELECT TO authenticated USING (true)`. Só *adicionar* a policy de org e deixar a `USING(true)` → **isolamento vira no-op silencioso**. Toda tabela liftada exige **`DROP POLICY` das originais** antes de criar as de org. Macro canônica `[RLS-ORG]`:

```sql
-- [RLS-ORG]  (aplicar em cada tabela; troca <t> e a role de escrita)
ALTER TABLE public.<t> ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Authenticated can read <t>" ON public.<t>;   -- mata a USING(true) do Nina
DROP POLICY IF EXISTS "Admins manage <t>"          ON public.<t>;   -- mata has_role 2-arg
CREATE POLICY "<t>_select" ON public.<t> FOR SELECT TO authenticated USING (public.user_belongs_to_org(auth.uid(), org_id));
CREATE POLICY "<t>_insert" ON public.<t> FOR INSERT TO authenticated WITH CHECK (public.user_belongs_to_org(auth.uid(), org_id));
CREATE POLICY "<t>_update" ON public.<t> FOR UPDATE TO authenticated USING (public.user_belongs_to_org(auth.uid(), org_id)) WITH CHECK (public.user_belongs_to_org(auth.uid(), org_id));
CREATE POLICY "<t>_delete" ON public.<t> FOR DELETE TO authenticated USING (public.has_role(auth.uid(), org_id, 'admin'));
```
4. **Edges rodam com service-role (RLS bypassada)** → escopo de org **explícito no código E nos parâmetros de RPC** (`p_org_id`).

### 4.1 Catálogo `[net-new]`

Extensões (Nina já as usa; `product_search_index` usa `extensions.vector(768)`+HNSW cosine, `search_tsv GENERATED ... to_tsvector('portuguese', search_text)`, `pg_trgm` gin em `products.name`/`sku`):

```sql
CREATE EXTENSION IF NOT EXISTS vector   SCHEMA extensions;
CREATE EXTENSION IF NOT EXISTS pg_trgm  SCHEMA extensions;
-- tsvector é core; pt-BR via to_tsvector('portuguese', ...)
```

**`products`** (real: `id, name, description, price, sku, stock_quantity, category_id, is_active, cover_image_url` + extensões do pivot `unit, brand, supplier, package_qty, tax_rate, custom jsonb, ext_id`):
```sql
ALTER TABLE public.products
  ADD COLUMN org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE;
CREATE INDEX idx_products_org ON public.products (org_id);
-- índices trgm reais mantidos: idx_products_name_trgm / idx_products_sku_trgm (extensions.gin_trgm_ops)
CREATE UNIQUE INDEX products_org_sku_uniq ON public.products (org_id, sku) WHERE sku IS NOT NULL; -- upsert de import org-scoped
-- [RLS-ORG] sobre products  (DROP "Authenticated can read products" + "Admins can modify products")
```
Mesmo `+org_id` + `[RLS-ORG]` nas satélites reais: `product_categories`, `product_images`, `product_variations`, `product_custom_field_definitions`, `product_custom_field_values`.

**`product_search_index`** (real: `product_id, search_text, embedding extensions.vector(768), search_tsv (GENERATED, portuguese), content_hash, metadata jsonb, embedding_status CHECK(pending/processing/ready/error)`, HNSW `idx_product_search_embedding (m=16, ef_construction=200)`):
```sql
ALTER TABLE public.product_search_index ADD COLUMN org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE;
CREATE INDEX idx_psi_org ON public.product_search_index (org_id);
-- [RLS-ORG]
-- Ajustar upsert_product_search_index(p_product_id): copiar org_id de products no INSERT/UPDATE
--   (a função real HOJE NÃO grava org_id — é o ponto de vazamento na busca)
```

**`product_synonyms`** (real: `term, canonical_term, product_id, weight`) e **`catalog_uploads`** (real: `filename, storage_path, status CHECK(pending/processing/completed/failed/cancelled), total_rows, processed_rows, inserted_rows, updated_rows, failed_rows, error_report jsonb, column_mapping jsonb, options jsonb, uploaded_by`): `+org_id` + `[RLS-ORG]`. Buckets `catalog-uploads` e `quote-pdfs` com policy por prefixo `{org_id}/`.

**RPCs org-scoped** (assinaturas reais de `20260521000002_quote_pivot_search_v2.sql` — **acrescentar `p_org_id uuid` como 1º parâmetro e filtrar no corpo**):
```sql
CREATE OR REPLACE FUNCTION public.hybrid_search_products_v2(
  p_org_id uuid,                          -- NOVO 1º parâmetro
  query_embedding extensions.vector(768), query_text text, query_expansions text[] DEFAULT NULL,
  match_count int DEFAULT 10, vector_weight float DEFAULT 0.5, text_weight float DEFAULT 0.3,
  trigram_weight float DEFAULT 0.2, rrf_k int DEFAULT 60, filter_active_only boolean DEFAULT true, ...
) ... AS $$
  -- CTE filtered:         AND psi.org_id = p_org_id
  -- CTE trigram_results:   JOIN products p ... AND p.org_id = p_org_id
  -- fusão RRF (cosine HNSW + ts_rank_cd 'portuguese' + extensions.similarity name/sku), k=60
$$;
-- expand_query_with_synonyms(p_org_id uuid, query_text, similarity_threshold=0.35, max_expansions=10)
--   → filtrar product_synonyms ps WHERE ps.org_id = p_org_id
GRANT EXECUTE ... TO authenticated, service_role;
```
> **R4 (bug de embedding):** `embedQueryAuto` do `search-products` faz default OpenAI / fallback Gemini (espaço vetorial diferente na mesma dim 768) → **Gemini-only** em ingest E query; invalidar `embedding-cache` na troca. FlowCRM nem tem `OPENAI_API_KEY`.

### 4.2 Orçamento `[net-new]`

**`quotes`** (reais: `quote_number UNIQUE, conversation_id, contact_id, status CHECK(draft/pending_approval/approved/rejected/sent/expired/cancelled), subtotal, discount, discount_pct, tax, freight, total, currency, validity_days, expires_at, observations, customer_* (snapshot), pdf_url, pdf_storage_path, approval_required, approved_by/at, rejected_by/at, rejection_reason, sent_at, sent_message_id, created_by_agent, created_by`):
```sql
ALTER TABLE public.quotes
  ADD COLUMN org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE;
-- 'paid' NÃO existe no CHECK real; o trigger de Kanban mapeia status='paid'→won → precisa existir:
ALTER TABLE public.quotes DROP CONSTRAINT quotes_status_check,
  ADD CONSTRAINT quotes_status_check CHECK (status IN
    ('draft','pending_approval','approved','rejected','sent','expired','cancelled','paid'));
-- remapear FKs: conversation_id → whatsapp_conversations(id); contact_id já casa com contacts do FlowCRM
ALTER TABLE public.quotes DROP CONSTRAINT quotes_conversation_id_fkey,
  ADD CONSTRAINT quotes_conversation_id_fkey FOREIGN KEY (conversation_id)
      REFERENCES public.whatsapp_conversations(id) ON DELETE SET NULL;
CREATE INDEX idx_quotes_org_status ON public.quotes (org_id, status);
-- [RLS-ORG]  (DROP as 3 policies USING(true)/WITH CHECK(true) reais + "Admins can delete quotes" 2-arg)
```
**`quote_items`** (reais: `quote_id, product_id, position, product_snapshot jsonb, product_name, product_sku, quantity, unit, unit_price, discount, discount_pct, line_total, notes`) e **`quote_approvals`** (reais: `quote_id, action CHECK(approved/rejected/edited/reopened), actor_id, reason, diff jsonb`): `+org_id` + `[RLS-ORG]`. `_shared/quote-math.ts` (+`quote-math.test.ts`, 16 `Deno.test`) portado as-is.

**`stock_movements`** (reais: `product_id, delta, reason CHECK(manual_adjust/purchase/sale/quote_reserved/quote_released/inventory), related_quote_id, notes, actor_id`; trigger real `tg_apply_stock_movement` faz `stock_quantity = GREATEST(0, stock_quantity + NEW.delta)`): `+org_id` + `[RLS-ORG]`. `consume_stock_atomic(p_quote_id)` valida org.

**`org_commercial_settings`** `[net-new — dissolve o singleton app_settings id=1]`:
```sql
CREATE TABLE public.org_commercial_settings (
  org_id uuid PRIMARY KEY REFERENCES public.organizations(id) ON DELETE CASCADE,
  company_name text, company_doc text, company_address text, company_logo_url text,
  company_phone text, company_email text, company_website text,
  hitl_mode text NOT NULL DEFAULT 'supervised' CHECK (hitl_mode IN ('auto','supervised')),
  default_validity_days integer NOT NULL DEFAULT 7,
  default_discount_pct numeric NOT NULL DEFAULT 0,
  default_freight numeric NOT NULL DEFAULT 0,
  default_tax_pct numeric NOT NULL DEFAULT 0,
  quote_number_prefix text NOT NULL DEFAULT 'ORC',
  quote_observations_default text,
  whatsapp_send_caption text NOT NULL DEFAULT 'Segue seu orçamento em PDF. Qualquer dúvida me chama!',
  pix_key text, pix_holder text, pix_bank text, pix_instructions text,
  payment_required boolean NOT NULL DEFAULT false,
  llm_monthly_cap_usd numeric(12,2),                 -- cap de custo LLM (semente billing)
  quote_seq bigint NOT NULL DEFAULT 0,               -- contador per-org (substitui a sequence GLOBAL)
  quote_seq_year int NOT NULL DEFAULT extract(year from now()),
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.org_commercial_settings ENABLE ROW LEVEL SECURITY;
CREATE POLICY "ocs_select" ON public.org_commercial_settings FOR SELECT TO authenticated USING (public.user_belongs_to_org(auth.uid(), org_id));
CREATE POLICY "ocs_write"  ON public.org_commercial_settings FOR ALL TO authenticated
  USING (public.has_role(auth.uid(), org_id, 'admin')) WITH CHECK (public.has_role(auth.uid(), org_id, 'admin'));
-- ai_engine/ai_model NÃO entram aqui → vão para whatsapp_ai_config.model (respeitar, não hardcode — R8)
```

**`next_quote_number` per-org** (substitui `nextval('quote_number_seq')` — sequence global intercala tenants):
```sql
CREATE OR REPLACE FUNCTION public.next_quote_number(p_org_id uuid, prefix text DEFAULT NULL)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_n bigint; v_prefix text; v_year int := extract(year from now());
BEGIN
  UPDATE public.org_commercial_settings
    SET quote_seq = CASE WHEN quote_seq_year = v_year THEN quote_seq + 1 ELSE 1 END,
        quote_seq_year = v_year
    WHERE org_id = p_org_id
    RETURNING quote_seq, coalesce(prefix, quote_number_prefix, 'ORC') INTO v_n, v_prefix;  -- atômico por org
  RETURN format('%s-%s-%s', v_prefix, v_year::text, lpad(v_n::text, 5, '0'));
END $$;
-- quote_number vira UNIQUE(org_id, quote_number) em vez de global
```
> `tg_assign_quote_number` real lê `app_settings WHERE id=1` → **reescrever** para `next_quote_number(NEW.org_id)` (§4.6).

### 4.3 Kanban `[reconciliação mínima — sem novas tabelas]`

```sql
ALTER TABLE public.deals ADD COLUMN quote_id uuid REFERENCES public.quotes(id) ON DELETE SET NULL;
CREATE UNIQUE INDEX deals_org_quote_uniq ON public.deals (org_id, quote_id) WHERE quote_id IS NOT NULL;  -- upsert idempotente sob concorrência
ALTER TABLE public.whatsapp_ai_config ADD COLUMN quote_stage_map jsonb NOT NULL DEFAULT '{}'::jsonb;     -- {quote_status: stage_id}
```
Trigger (enum real `deal_status('open','won','lost')`, colunas reais `deals.title/value/stage_id/contact_id/status/quote_id`; **substitui** `tg_quote_to_lead_stage` do Nina):
```sql
CREATE OR REPLACE FUNCTION public.tg_quote_to_deal_stage()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_cfg public.whatsapp_ai_config%ROWTYPE; v_stage uuid; v_deal uuid;
BEGIN
  SELECT * INTO v_cfg FROM public.whatsapp_ai_config WHERE org_id = NEW.org_id;
  v_stage := COALESCE((v_cfg.quote_stage_map ->> NEW.status)::uuid, v_cfg.lead_stage_id);
  SELECT id INTO v_deal FROM public.deals WHERE org_id = NEW.org_id AND quote_id = NEW.id;
  IF v_deal IS NULL THEN
    INSERT INTO public.deals (org_id, title, value, stage_id, contact_id, status, quote_id)
    VALUES (NEW.org_id, NEW.quote_number, NEW.total, v_stage, NEW.contact_id, 'open', NEW.id)
    RETURNING id INTO v_deal;
  ELSE
    UPDATE public.deals SET stage_id = COALESCE(v_stage, stage_id), value = NEW.total,
      status = CASE WHEN NEW.status='paid' THEN 'won'
                    WHEN NEW.status IN ('rejected','expired') THEN 'lost' ELSE 'open' END,
      updated_at = now() WHERE id = v_deal;
  END IF; RETURN NEW;
END $$;
CREATE TRIGGER tg_quote_to_deal_stage_iu AFTER INSERT OR UPDATE OF status ON public.quotes
  FOR EACH ROW EXECUTE FUNCTION public.tg_quote_to_deal_stage();
```
Auto-move por IA: edge `zernio-deal-autopilot` reusa a action **`move_deal_stage`** do `process-automation` (órfão, 0 invocações) via `callAiJson` (`_shared/ai-gateway.ts`) → grava em `automation_logs` (`:314`, já existe) para explicabilidade.

### 4.4 Mensageria Zernio `[net-new]`

**`zernio_connections`** (primário — substitui `meta_connections`; `ZERNIO_API_KEY` cifrada por org):
```sql
CREATE TABLE public.zernio_connections (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  label text NOT NULL,
  zernio_account_id text NOT NULL,               -- conta Zernio (embedded signup)
  phone_number_id text,                          -- número conectado
  channel text NOT NULL DEFAULT 'whatsapp',      -- whatsapp|instagram|messenger|telegram|...
  api_key_encrypted text NOT NULL,               -- sk_<64hex> cifrado AES-GCM (ENCRYPTION_KEY)
  webhook_secret text,                           -- HMAC do webhook (esquema a confirmar — R15)
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now(),
  UNIQUE(org_id, zernio_account_id, phone_number_id)
);
ALTER TABLE public.zernio_connections ENABLE ROW LEVEL SECURITY;
CREATE POLICY "zc_select" ON public.zernio_connections FOR SELECT TO authenticated USING (public.user_belongs_to_org(auth.uid(), org_id));
CREATE POLICY "zc_write"  ON public.zernio_connections FOR ALL TO authenticated
  USING (public.has_role(auth.uid(), org_id, 'admin')) WITH CHECK (public.has_role(auth.uid(), org_id, 'admin'));
-- api_key_encrypted NUNCA sai para o front (view sem essa coluna / column-privilege revogado)
```
**`whatsapp_instances`** (FlowCRM real: `org_id, instance_name, provider_type DEFAULT 'evolution_self_hosted'` — **sem CHECK e sem `meta_connection_id`**; Doc-3 verificou o schema real):
```sql
ALTER TABLE public.whatsapp_instances
  ADD COLUMN zernio_connection_id uuid REFERENCES public.zernio_connections(id) ON DELETE SET NULL,
  ADD COLUMN meta_connection_id   uuid REFERENCES public.meta_connections(id)   ON DELETE SET NULL,  -- NOVO (legado)
  ALTER COLUMN provider_type SET DEFAULT 'zernio',      -- §0.0: Zernio é PRIMÁRIO
  ADD CONSTRAINT wa_provider_chk CHECK
    (provider_type IN ('zernio','evolution_self_hosted','evolution_cloud','official'));
```
**`meta_connections`** `[net-new no FlowCRM; fallback do MetaCloudTransport]` — adaptar de meta-guru (`user_id`→`org_id`, `access_token` plaintext → `access_token_encrypted` AES-GCM):
```sql
CREATE TABLE public.meta_connections (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  label text NOT NULL, waba_id text NOT NULL, phone_number_id text NOT NULL, display_phone_number text,
  access_token_encrypted text NOT NULL, app_secret_encrypted text,          -- AES-GCM
  webhook_verify_token text NOT NULL DEFAULT encode(gen_random_bytes(24),'hex'),
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now(),
  UNIQUE(org_id, waba_id, phone_number_id)
);   -- [RLS-ORG] com escrita has_role(...,'admin')
```
**`templates` (espelho)** `[net-new; adaptar meta-guru — user_id→org_id]`:
```sql
CREATE TABLE public.templates (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  zernio_template_id text,                         -- id no Zernio (espelho de get-whatsapp-templates)
  meta_template_id text,                           -- legado (submit-template Meta)
  name text NOT NULL, category text NOT NULL DEFAULT 'MARKETING',
  language text NOT NULL DEFAULT 'pt_BR', components jsonb NOT NULL DEFAULT '[]'::jsonb,
  samples jsonb, status text NOT NULL DEFAULT 'draft',
  quality_rating text, validation_score integer, labels text[],
  zernio_connection_id uuid REFERENCES public.zernio_connections(id) ON DELETE SET NULL,
  created_at timestamptz DEFAULT now(), updated_at timestamptz DEFAULT now(),
  UNIQUE(org_id, name, language)
);   -- [RLS-ORG]; validação mantida client-side (templateValidation.ts/spamWords.ts/metaLanguages.ts)
```
**`broadcast_campaigns` / `broadcast_recipients` / `dispatch_profiles`** `[net-new; adaptar whatsapp-flow — RLS USING(true)→org]`. Reais de `broadcast_campaigns`: `name, message_template, message_type, media_url, instance_id, delay_min_ms, delay_max_ms, batch_size, delay_between_batches, next_batch_at, column_mapping, custom_fields text[], status CHECK(draft/processing/paused/completed/failed), total_recipients, sent_count, failed_count, rotation_strategy, instance_ids uuid[]`. `broadcast_recipients`: `campaign_id, phone_number, variables jsonb, status CHECK(pending/sent/failed/skipped), error_message, sent_at`. `dispatch_profiles`: `name, delay_min_s, delay_max_s, batch_size, pause_between_batches_min, is_default` (seeds **Conservador/Moderado/Agressivo**).
```sql
-- broadcast_campaigns / dispatch_profiles: ADD COLUMN org_id ... + [RLS-ORG]
ALTER TABLE public.broadcast_recipients ADD COLUMN org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE; -- denormalizado p/ RLS direta + índice
-- lock atômico de lote via next_batch_at (broadcast-processor, LOCK_DURATION_S=90); disparo passa por
--   resolveTransport().createBroadcast() (Zernio create-broadcast) — §4.5
-- depreca campaigns / campaign_recipients (campaign-dispatcher ingênuo)
```
**Filas inbound** `[net-new; adaptar Nina — +org_id + RPCs de claim por org]`. Reais: `message_grouping_queue(whatsapp_message_id, phone_number_id, message_data jsonb, contacts_data jsonb, processed, process_after DEFAULT now()+20s, message_id)`, `nina_processing_queue(message_id UNIQUE, conversation_id, contact_id, context_data jsonb, status queue_status, priority, retry_count, scheduled_for)`, `send_queue(conversation_id, contact_id, message_type, from_type DEFAULT 'nina', content, media_url, metadata jsonb, status queue_status, retry_count, scheduled_at, message_id)`:
```sql
-- RENOMEAR nina_processing_queue → sdr_processing_queue (nome canônico em todo o plano)
-- as 3 filas: ADD COLUMN org_id ... + [RLS-ORG]
CREATE OR REPLACE FUNCTION public.claim_send_queue(p_org_id uuid, p_limit int DEFAULT 10)
RETURNS SETOF public.send_queue LANGUAGE sql AS $$
  UPDATE public.send_queue s SET status='processing'
  WHERE s.id IN (SELECT id FROM public.send_queue
                 WHERE org_id=p_org_id AND status='pending' AND scheduled_at<=now()
                 ORDER BY priority, scheduled_at FOR UPDATE SKIP LOCKED LIMIT p_limit)
  RETURNING s.*; $$;
-- substrato inbound = 1 webhook único Zernio (§4.5) → roteia p/ sdr-agent ou humano por whatsapp_ai_config.is_active
```

### 4.5 Inteligência `[esboço — org-scoped + 4-policy]`

**Cap de custo LLM** (semente de billing):
```sql
CREATE TABLE public.llm_usage (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  edge_function text NOT NULL, model text NOT NULL,
  prompt_tokens int NOT NULL DEFAULT 0, completion_tokens int NOT NULL DEFAULT 0,
  cost_usd numeric(10,6) NOT NULL DEFAULT 0,
  ref_type text, ref_id uuid,              -- conversation/quote/broadcast
  created_at timestamptz NOT NULL DEFAULT now()
);   -- [RLS-ORG] (SELECT org; INSERT service-role)
CREATE INDEX idx_llm_usage_org_month ON public.llm_usage (org_id, date_trunc('month', created_at));
-- cap em org_commercial_settings.llm_monthly_cap_usd; guard em _shared antes de cada callAiJson
```
**DNA de vendas** (objeções+win-rate, antipadrões n-gram+lift, score/vendedor; **pré-req: anonimização LGPD**): tabelas `conversation_analyses(conversation_id, seller_id, deal_id, outcome CHECK(won/lost/open), quality_score, summary, analysis jsonb)`, `sales_objections(objection, occurrences, won_after, win_rate, best_rebuttal)`, `sales_antipatterns(ngram, lift, support, loss_correlation)`, `seller_scores(seller_id, period, score, breakdown jsonb, UNIQUE(org_id,seller_id,period))` — todas `+org_id` + `[RLS-ORG]`; export fine-tune JSONL (OpenAI/Gemini) = edge sobre `conversation_analyses` anonimizadas.

**RFV** (`calculate_rfv`, NTILE adaptativo, 11 segmentos):
```sql
CREATE TABLE public.rfv_scores (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  contact_id uuid NOT NULL REFERENCES public.contacts(id) ON DELETE CASCADE,
  recency_days int, frequency int, monetary numeric,
  r_score int, f_score int, v_score int,           -- 1..5 via NTILE
  segment text,                                     -- 11 segmentos (segmentRules.ts)
  computed_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(org_id, contact_id));   -- [RLS-ORG]
-- calculate_rfv(p_org_id uuid): NTILE(5) OVER (PARTITION BY org_id ...) sobre a base de "transações"
```
> **DECISÃO EM ABERTO (não escolher em silêncio):** o que é "transação" no RFV? `deals` com `status='won'` **vs** faturamento real (`quotes.status='paid'`). Formalizada como tarefa **F3-E5-T1**. **Default recomendado: won-deal** (dado já presente), com hook para faturamento quando houver billing.

### 4.6 Camada `supabase/functions/_shared/transport.ts`

Interface única mantida; **`ZernioTransport` é o provider PRIMÁRIO**. Os endpoints `get-whatsapp-templates`, `create-broadcast`, `list-inbox-conversations` **não cabem** na interface genérica (só `send`/`getStatus`/`connect`) → ficam como **métodos específicos do ZernioTransport** (o `broadcast-processor`/UI narrowam para Zernio via capability check).

```ts
// supabase/functions/_shared/transport.ts
export type ProviderType = "zernio" | "evolution_self_hosted" | "evolution_cloud" | "official";
const ZERNIO_BASE = "https://zernio.com/api/v1";

export interface TransportCapabilities {
  officialTemplates: boolean; freeformOutside24h: boolean; qrPairing: boolean; mediaByUrl: boolean;
}
export interface SendInput {
  orgId: string; instanceId: string; to: string;   // E.164
  kind: "text"|"image"|"video"|"document"|"audio"|"template";
  content?: string; mediaUrl?: string; mime?: string; caption?: string; fileName?: string;
  template?: { name: string; language: string; variables?: Record<string,string[]>;
               headerMedia?: { type: string; url: string } };
}
export interface SendResult { ok: boolean; providerMessageId: string|null; raw: unknown; error?: string; }
export interface WhatsAppTransport {
  readonly provider: ProviderType; readonly capabilities: TransportCapabilities;
  send(input: SendInput): Promise<SendResult>;
  getStatus(instance: unknown): Promise<{ status: string; qr?: string }>;
  connect?(instance: unknown): Promise<{ qr?: string; status: string }>;   // só Evolution (QR)
}

// ---------- ZernioTransport (PRIMÁRIO) ----------
export class ZernioTransport implements WhatsAppTransport {
  readonly provider = "zernio" as const;
  readonly capabilities = { officialTemplates: true, freeformOutside24h: false, qrPairing: false, mediaByUrl: true };
  constructor(private apiKey: string, private conn: { phone_number_id?: string; channel: string }) {}
  private h() { return { "Authorization": `Bearer ${this.apiKey}`, "Content-Type": "application/json" }; }

  async send(i: SendInput): Promise<SendResult> {
    // slug de envio: POST /messages/send-message  (⚠ HIPÓTESE — SLUG EXATO A CONFIRMAR NA DOC — R15)
    const body = i.kind === "template"
      ? { to: i.to, phone_number_id: this.conn.phone_number_id, type: "template",
          template: { name: i.template!.name, language: i.template!.language, variables: i.template!.variables } }
      : { to: i.to, phone_number_id: this.conn.phone_number_id, type: i.kind,
          text: i.content, media_url: i.mediaUrl, caption: i.caption, filename: i.fileName };
    const r = await fetch(`${ZERNIO_BASE}/messages/send-message`, { method: "POST", headers: this.h(), body: JSON.stringify(body) });
    const raw = await r.json().catch(() => ({}));
    return { ok: r.ok, providerMessageId: raw?.message_id ?? raw?.id ?? null, raw, error: r.ok ? undefined : `zernio ${r.status}` };
  }
  async getStatus() { return { status: "connected" }; }  // Zernio: sem QR (embedded signup / getConnectUrl)

  // --- métodos específicos Zernio (fora da interface genérica) ---
  async getTemplates() {                                   // GET /whatsapp/get-whatsapp-templates (verbatim/confirmado)
    const r = await fetch(`${ZERNIO_BASE}/whatsapp/get-whatsapp-templates`, { headers: this.h() }); return r.json();
  }
  async createBroadcast(p: { template: string; recipients: {to:string; variables?:Record<string,string>}[] }) {
    // POST /broadcasts/create-broadcast (verbatim/confirmado; 100 dest/req → chunk no broadcast-processor)
    const r = await fetch(`${ZERNIO_BASE}/broadcasts/create-broadcast`, { method:"POST", headers:this.h(), body: JSON.stringify(p) }); return r.json();
  }
  async listInboxConversations(cursor?: string) {          // GET /messages/list-inbox-conversations (verbatim/confirmado)
    const u = new URL(`${ZERNIO_BASE}/messages/list-inbox-conversations`); if (cursor) u.searchParams.set("cursor", cursor);
    const r = await fetch(u, { headers: this.h() }); return r.json();
  }
}

// ---------- Fallbacks de migração (legado) — corpo colapsado, capabilities load-bearing ----------
export class EvolutionTransport implements WhatsAppTransport {   // embrulha evoFetch() de _shared/evolution.ts
  readonly provider = "evolution_self_hosted" as const;
  readonly capabilities = { officialTemplates: false, freeformOutside24h: true, qrPairing: true, mediaByUrl: true };
  async send(i: SendInput): Promise<SendResult> { /* driver = evolution-send-message; kind:"template" → erro de capacidade */ return {} as SendResult; }
  async getStatus() { return { status: "unknown" }; }
  async connect() { return { qr: "", status: "connecting" }; }
}
export class MetaCloudTransport implements WhatsAppTransport {   // lê meta_connections decifrado; Graph v22.0
  readonly provider = "official" as const;
  readonly capabilities = { officialTemplates: true, freeformOutside24h: false, qrPairing: false, mediaByUrl: true };
  async send(i: SendInput): Promise<SendResult> { /* POST graph.facebook.com/v22.0/{phone_number_id}/messages */ return {} as SendResult; }
  async getStatus() { return { status: "connected" }; }
}

// ---------- Fábrica ----------
export async function resolveTransport(orgId: string, instanceId: string): Promise<WhatsAppTransport> {
  const inst = await sb.from("whatsapp_instances").select("provider_type, zernio_connection_id, meta_connection_id")
                 .eq("id", instanceId).eq("org_id", orgId).single();   // escopo de org EXPLÍCITO (service-role)
  switch (inst.provider_type) {
    case "zernio": {
      const c = await sb.from("zernio_connections").select("api_key_encrypted, phone_number_id, channel")
                   .eq("id", inst.zernio_connection_id).eq("org_id", orgId).single();
      return new ZernioTransport(await decrypt(c.api_key_encrypted), c);   // _shared/crypto.ts
    }
    case "official": return new MetaCloudTransport(/* meta_connections decifrado */);
    default:         return new EvolutionTransport();
  }
}
```
**Call-sites redirecionados:** `omni-send-message` switch `ch.type` (delega `type=whatsapp` à fábrica) · `broadcast-processor` → `resolveTransport().createBroadcast()` · `process-automation` action `send_whatsapp` → `resolveTransport().send()` · `evolution-send-message` vira driver interno do `EvolutionTransport`.

### 4.7 Segredos, config & webhook

**Cifra (R7).** `_shared/crypto.ts` (liftado do analytics): AES-GCM `base64(iv[12] || ct+tag)`, chave `ENCRYPTION_KEY` (32 bytes) criada **antes** do 1º cadastro Zernio/WABA (se cifrar com service-role e a chave rotacionar, tokens ficam irrecuperáveis). Cifrados: `zernio_connections.api_key_encrypted`, `meta_connections.access_token_encrypted`/`app_secret_encrypted`, e migração dos hoje-plaintext `whatsapp_instances.api_key`, `whatsapp_instance_secrets`, `org_secrets`, `google_oauth_tokens`. **Segredos só decifrados dentro das edges** — nunca trafegam ao front.

```ts
export async function decrypt(b64: string): Promise<string> { /* AES-GCM, key = Deno.env.get("ENCRYPTION_KEY") */ }
```

**`supabase/config.toml`** — hoje só `evolution-webhook`, `validate-evolution-key`, `typeflow-submit` têm `verify_jwt=false` (R10). Adicionar o webhook único do Zernio:
```toml
[functions.zernio-webhook]      # inbound + status + read, TODOS os canais, 1 endpoint
verify_jwt = false
```
**Webhook único `zernio-webhook`** (dissolve o R6 "dois webhooks na mesma instância"): recebe inbound/status/read → valida assinatura (**esquema HMAC A CONFIRMAR — R15**; enquanto isso, validar por `webhook_secret` de `zernio_connections` + constant-time compare, espelhando `verifyHmac()` do analytics) → resolve `org_id` pelo `phone_number_id`/`zernio_account_id` → roteia:
- **inbound** → se `whatsapp_ai_config.is_active` e dentro de `working_hours` → enfileira em `message_grouping_queue`/`sdr_processing_queue` (org-scoped) p/ o `sdr-agent`; senão caminho humano (`assign-conversation`/`classify-message-urgency`);
- **status/read** → upsert `message_events` (pricing `numeric(10,6)`) casando `providerMessageId` do envio.

### 4.8 Migração & reconciliação (single-tenant → org-scoped)

**Dissolver o singleton `app_settings (id=1)`** (R5 — vaza cross-tenant):
- Campos comerciais reais (`company_*`, `hitl_mode`, `default_validity_days`, `default_discount_pct`, `default_freight`, `default_tax_pct`, `quote_number_prefix`, `quote_observations_default`, `whatsapp_send_caption`) + PIX/pagamento → **`org_commercial_settings(org_id)`** (§4.2). `ai_engine`/`ai_model` → `whatsapp_ai_config.model`.
- **Reescrever `tg_assign_quote_number`**: hoje lê `SELECT quote_number_prefix FROM app_settings WHERE id=1` → ler `org_commercial_settings` por `NEW.org_id` e chamar `next_quote_number(NEW.org_id)`.
- **Auditar todo `.eq('id',1)`** em `quote-engine`/`search-products` antes do go-live multi-tenant.
- `DROP TABLE public.app_settings` só após backfill de cada org.

**Numeração & métricas org-scoped:**
- `next_quote_number` per-org (§4.2); `quote_number` → `UNIQUE(org_id, quote_number)`.
- **View `dashboard_metrics`** do Nina (single-tenant, agrega `quotes`/`messages`/`conversations`/`contacts` **sem filtro de org**) → **dropar e reescrever** org-scoped (`quotes_timeseries`/`top_quoted_products` idem, ganham `p_org_id`).

**Matar a maquinaria de lead do Nina (não portar):**
- `DROP TRIGGER quote_to_lead_stage_insert`, `quote_to_lead_stage_update` + `DROP FUNCTION tg_quote_to_lead_stage` → substituídos por `tg_quote_to_deal_stage` (§4.3).
- **NÃO criar** `contacts.lead_stage`/`lead_score`/`lead_stage_updated_at`/`last_quote_*` (a progressão é por `deals.stage_id`, não coluna text). O agente upserta `contacts` por `phone`+`org_id`.

**Reconciliação de conversas:** `conversations`/`messages`/`nina_context` do Nina → `whatsapp_conversations`/`whatsapp_messages` reais (`direction in/out`, `evolution_id UNIQUE`); rascunho de orçamento (`nina_context.quote`) → `whatsapp_conversations.ai_context jsonb` (coluna real, `:526`).

**Onboarding multi-tenant:** `handle_new_user` real (`:672`) só cria `profiles` (não força org — o resíduo `LIMIT 1` é da doc-mãe); usar `create_organization_for_user`/`invitations`/`invite-member` já existentes. Pré-requisito de isolamento antes de empilhar os P0.

**Código morto do Nina a NÃO portar** (`nina-orchestrator/index.ts`, 4533 ln ~60% morto → `sdr-agent` ~600-800 ln):
- Agendamento: `create/reschedule/cancel_appointment` (+`*FromAI`), `pipeline-stage-notification`, `seed-appointments`, closer round-robin + webhook n8n.
- Motor multi-agente: `resolveFlowAgent`/`executeAgentCall`/`evaluateRouterAndTransition`/`handleNodeTransition`/`followNextEdge`/`checkAgentTimeout`; nós router/department/sub_agent/ai_classifier/delay/tag/webhook; `AgentFlowBuilder.tsx`.
- TTS ElevenLabs (`send_audio_response`, `generateAudioElevenLabs`, bucket `audio-messages`) e image-gen (`send_image_response`, `generateImage`).
- Caminho consultivo legado "Viver de IA": `search_products`+`send_product_image`+`price_tier`/ocultação de preço + `handoff_to_consultant` (telefone hardcoded) — **contradiz** o agente de orçamento. Manter só `search_catalog` + tools de orçamento.
- Duplicações que o FlowCRM já faz: `followup-*` (→ email sequences/automations), `rag-search`/`generate-embeddings*`/knowledge upload (→ `kb_articles`), `sync-tiny-products` (ERP-específico).
- **Tabelas mortas (não migrar):** `deals`/`deal_activities`/`pipeline_stages` legados do Nina, `appointments`, `broadcast_campaigns/recipients` do Nina, `followup_*`, `agent_flows/_nodes/_edges`, `knowledge_files/chunks`, `rag_query_logs`, `tiny_sync_jobs`, `message_processing_queue`.
- Identidade: limpar `metadata.json`/`package.json` ("Viver de IA"), resíduo "EduFlow CRM" no `Sidebar.tsx`, nomes hardcoded (`mateus`/`igor`/`fe`/`Jonatas`).

---

## 5. Backlog executável por fase (Fase 0..4)

> **Legenda** · **Camada:** DB/edge/front/infra · **Esf.:** P/M/G · **Dep:** IDs pré-requisitos · **AC:** critério de aceite (1 frase testável). DDL/artefatos referenciados por nome na §4 — **não re-inlinar SQL aqui**.
> **Dependências fortes:** (1) transporte existe antes do outbound do SDR; (2) template aprovado **e** transporte antes do broadcast; (3) isolamento por org (RLS) provado na Fase 0 **antes** de empilhar features.

### FASE 0 — Fundação segura, multi-tenant e transporte Zernio (bloqueante)
**Saída:** (1) suíte prova org A não lê/escreve org B em ≥10 tabelas-núcleo, como gate de CI; (2) `ENCRYPTION_KEY` criado e `crypto.ts` round-trip testado; (3) `omni-send-message` roteia WhatsApp via `resolveTransport()` (default `ZernioTransport`) com contrato testado; (4) novo signup entra por convite; (5) rebrand Zernio não quebra rota.

**F0-E1 — Suíte de isolamento por org (RLS) + contrato de edges** *(bloqueante — R1)*
| ID | Título | Camada | Esf. | Dep | AC |
|----|--------|--------|------|-----|----|
| F0-E1-T1 | Harness `seedTwoOrgs()` (2 orgs + owner/member, clients autenticados) | infra/test | P | — | Helper cria org A/B com papéis e retorna clients Supabase reutilizáveis. |
| F0-E1-T2 | Testes de **leitura cruzada** em ≥10 tabelas-núcleo (deals, contacts, companies, pipelines, pipeline_stages, activities, tasks, proposals, contracts, whatsapp_conversations, whatsapp_messages, kb_articles) | infra/test | M | F0-E1-T1 | SELECT autenticado de A não retorna nenhuma linha de B. |
| F0-E1-T3 | Testes de **escrita cruzada + escalada de privilégio** (INSERT/UPDATE/DELETE + `has_role owner/admin`) | infra/test | M | F0-E1-T1 | Member de B recebe erro ao UPDATE/DELETE linha de A e em escrita privilegiada. |
| F0-E1-T4 | Testes de **contrato** de `omni-send-message`/`evolution-webhook` | infra/test | M | F0-E1-T1 | Cada edge rejeita request sem org/JWT e devolve shape esperado no happy-path mockado. |
| F0-E1-T5 | Portar padrão `Deno.test` (estilo `quote-math.test.ts`) para o núcleo financeiro/forecast existente | edge/test | P | — | ≥1 suíte `Deno.test` verde sobre lógica financeira existente. |
| F0-E1-T6 | Ligar suíte ao CI (Vitest + Deno test) como **gate bloqueante** | infra | P | F0-E1-T2,T3,T4 | PR que introduz vazamento reprova o CI. |

**F0-E2 — Criptografia de segredos** *(R7)*
| ID | Título | Camada | Esf. | Dep | AC |
|----|--------|--------|------|-----|----|
| F0-E2-T1 | Criar secret `ENCRYPTION_KEY` (32B) no ambiente das edges | infra | P | — | Disponível às edges, ausente do repo e dos logs. |
| F0-E2-T2 | Liftar `_shared/crypto.ts` (§4.7) + testes | edge | P | F0-E2-T1 | `Deno.test` prova encrypt→decrypt idempotente e falha com chave errada. |
| F0-E2-T3 | Política: segredos só decifrados **nas edges**; cifrar `whatsapp_instance_secrets`/`org_secrets`/`integration_configs`/`google_oauth_tokens` | edge | M | F0-E2-T2 | Nenhuma edge devolve token em claro ao front; leitura passa por `crypto` em teste. |

**F0-E3 — Transporte provider-agnostic + `ZernioTransport` (primário)** *(R3, R14)*
| ID | Título | Camada | Esf. | Dep | AC |
|----|--------|--------|------|-----|----|
| F0-E3-T1 | Criar `_shared/transport.ts` (tipos + fábrica `resolveTransport`, §4.6) | edge | M | F0-E2-T2 | Compila e seleciona a impl por `whatsapp_instances.provider_type`. |
| F0-E3-T2 | Migration: `whatsapp_instances` CHECK ganha `'zernio'` e **default `'zernio'`**; **ADD** `meta_connection_id` (legado) (§4.4) | DB | P | — | Novo instance nasce `'zernio'` e o CHECK aceita os 4 valores. |
| F0-E3-T3 | Criar `zernio_connections` (§4.4) + RLS + secret `ZERNIO_API_KEY` por org (cifrado) | DB | M | F0-E2-T2, F0-E1-T2 | Isolamento cobre `zernio_connections` e a credencial é gravada cifrada. |
| F0-E3-T4 | Implementar `ZernioTransport` (`send` text/media/template + `getStatus`; capabilities `{officialTemplates:true, freeformOutside24h:false, qrPairing:false, mediaByUrl:true}`) | edge | M | F0-E3-T1,T3 | Contrato de `send` passa com HTTP mockado e capabilities batem. |
| F0-E3-T5 | Implementar `EvolutionTransport` (embrulha `evoFetch()`; `send(template)` lança erro de capacidade) | edge | P | F0-E3-T1 | Contrato passa e `send` de template lança erro de capacidade. |
| F0-E3-T6 | Repontar `omni-send-message` para `resolveTransport().send()` no `type=whatsapp` | edge | M | F0-E3-T4,T5, F0-E1-T4 | Envio WhatsApp roteia pela fábrica sem regressão no contrato. |
| F0-E3-T7 | Repontar demais call-sites (`process-automation`; `evolution-send-message`→driver interno) | edge | P | F0-E3-T4,T5 | `grep` de envio WhatsApp fora de `resolveTransport()` = 0 nos call-sites de app. |
| F0-E3-T8 | (Legado) constante `_shared/meta.ts` (Graph `v22.0`) p/ o `MetaCloudTransport` de fallback da Fase 2 | edge | P | — | Uma única constante de versão referenciada pelo transporte legado. |

**F0-E4 — Onboarding por convite (multi-tenant real)**
| ID | Título | Camada | Esf. | Dep | AC |
|----|--------|--------|------|-----|----|
| F0-E4-T1 | Reescrever `handle_new_user`: remover `SELECT id FROM organizations LIMIT 1` | DB | M | — | Signup novo fica sem `profiles.org_id`; `useOrg` bloqueia render até criar/aceitar org. |
| F0-E4-T2 | Fluxo "criar org **ou** aceitar convite" (`invitations`/`invite-member`/`create_organization_for_user`) | edge/front | M | F0-E4-T1 | Convidado recebe `user_roles`+`profiles.org_id` corretos sem regredir isolamento. |
| F0-E4-T3 | Teste de integração do onboarding | infra/test | P | F0-E4-T1,T2, F0-E1-T1 | Signup A não enxerga dado da org do signup B. |

**F0-E5 — Rebrand Zernio + reconciliação de docs** *(R2)*
| ID | Título | Camada | Esf. | Dep | AC |
|----|--------|--------|------|-----|----|
| F0-E5-T1 | Identidade Zernio em `src/contexts/ThemeContext.tsx`; limpar "EduFlow CRM"/"Viver de IA" | front | P | — | App renderiza marca Zernio; `grep` de resíduos na UI = 0. |
| F0-E5-T2 | Atualizar `metadata.json`/`package.json` | infra | P | — | Nenhum "SaaS Platform"/"Viver de IA" no bundle. |
| F0-E5-T3 | Regenerar docs 02/07 do filesystem (64 funções; WhatsApp = stack primário) | infra/docs | P | — | Docs refletem contagem real e stack ativo. |
| F0-E5-T4 | Smoke test das rotas lazy de `src/App.tsx` pós-rebrand | infra/test | P | F0-E5-T1 | Todas as rotas montam sem erro. |

**F0-E6 — Hardening transversal de webhooks / RBAC** *(R10, R11)*
| ID | Título | Camada | Esf. | Dep | AC |
|----|--------|--------|------|-----|----|
| F0-E6-T1 | Padronizar `config.toml` `verify_jwt=false` p/ webhooks externos (`evolution-webhook`, `meta-webhook`, `inbound-webhook`, `twilio-voice-webhook`, `public-api`) + provisionar `zernio-webhook` | infra | P | — | Todo webhook externo declarado no `config.toml` e valida no deploy. |
| F0-E6-T2 | Scaffold `usePermission` + espelho RLS/edge sobre `role_permissions` (fundação; enforcement em F2) | front/DB | M | — | `usePermission(perm)` resolve por papel e a RLS consulta `role_permissions` em ≥1 teste. |

### FASE 1 — Agente SDR + Kanban auto + catálogo/busca híbrida
**Saída:** cliente manda "5 sacos de cimento" no WhatsApp → agente busca catálogo, monta orçamento, gera PDF, e o deal aparece/move no Kanban; `supervised` segura em "Aguardando aprovação"; `quote-math.test.ts` verde; tudo org-scoped com a suíte passando.
> **Coerência de transporte (Fase 1):** outbound roda sobre os **números Evolution existentes** (`EvolutionTransport`). `'zernio'` é o **default de schema**; a conexão viva (Embedded Signup) chega na Fase 2 — até lá `resolveTransport()` recai no Evolution para orgs sem `zernio_connections` ativo (história de fallback R14).

**F1-E1 — Catálogo + busca híbrida** *(R4)* — cria §4.1
| ID | Título | Camada | Esf. | Dep | AC |
|----|--------|--------|------|-----|----|
| F1-E1-T1 | Habilitar `vector`(HNSW), `pg_trgm`, `tsvector` pt-BR | DB | P | — | Extensões e índices HNSW/trigram/GIN criados sem erro. |
| F1-E1-T2 | Criar tabelas de catálogo (+org_id, RLS `[RLS-ORG]`) + bucket `catalog-uploads` | DB | M | F0-E1-T2 | Isolamento coberto por teste em cada nova tabela. |
| F1-E1-T3 | RPCs `hybrid_search_products_v2`/`expand_query_with_synonyms` com `p_org_id` filtrado | DB | M | F1-E1-T1,T2 | RPC com service-role retorna só produtos da `p_org_id`. |
| F1-E1-T4 | Portar `search-products` (+org_id) e **fixar `embedQueryAuto`→Gemini-only** (invalidar cache) | edge | M | F1-E1-T3 | Ingest e query no mesmo engine Gemini; teste rejeita mistura de espaços vetoriais (R4). |
| F1-E1-T5 | Portar `generate-product-embeddings`+`csv-catalog-ingest`(+org_id) + `ai-column-mapper` *(quick win)* | edge | M | F1-E1-T4 | CSV mapeado por IA gera embeddings Gemini e produtos org-scoped. |
| F1-E1-T6 | Front `Catalogo`/`Sinonimos`/`Estoque` + hooks react-query | front | M | F1-E1-T4 | Tela org-scoped e busca híbrida ranqueada. |

**F1-E2 — Orçamento HITL + dissolução do singleton** *(R5, R12)* — cria §4.2, §4.8
| ID | Título | Camada | Esf. | Dep | AC |
|----|--------|--------|------|-----|----|
| F1-E2-T1 | Criar `quotes`/`quote_items`/`quote_approvals`/`stock_movements` (+org_id, RLS); `contact_id`→`contacts` | DB | M | F0-E1-T2 | Isolamento coberto; trilha HITL registra `actor_id`. |
| F1-E2-T2 | `next_quote_number` **per-org** (eliminar `quote_number_seq` global) | DB | P | F1-E2-T1 | Dois tenants geram numeração independente sem intercalar. |
| F1-E2-T3 | Criar `org_commercial_settings` (§4.2) | DB | M | — | Toda leitura comercial resolve por `org_id`, nunca `id=1`. |
| F1-E2-T4 | Remover **todo `.eq('id',1)`** em `quote-engine`/`search-products` | edge | M | F1-E2-T3 | `grep ".eq('id',1)"` = 0 nos módulos de orçamento/busca. |
| F1-E2-T5 | Portar `quote-engine` (+org_id, CRUD por action) + `quote-math.ts` + `quote-math.test.ts`(16) | edge | M | F1-E2-T1,T2,T4 | Suíte verde e `quote-engine` cria/edita org-scoped. |
| F1-E2-T6 | Portar `generate-quote-pdf` (pdf-lib, bucket `quote-pdfs`) | edge | P | F1-E2-T5 | Gera PDF e salva no bucket org-scoped. |
| F1-E2-T7 | `consume_stock_atomic(p_quote_id)` valida org + registra `stock_movements` | DB | P | F1-E2-T1 | Consumo atômico rejeita quote de outra org. |
| F1-E2-T8 | Front `Orcamentos` (HITL: aprovar/rejeitar, trilha) + hooks | front | M | F1-E2-T5,T6 | Operador aprova `pending_approval` e a trilha fica registrada. |
| F1-E2-T9 | Validação de comprovante PIX → Gemini-vision **ou** `payment_required` desabilitável por org *(R12)* | edge | P | F1-E2-T3 | PIX usa Gemini-vision ou está desligado conforme `org_commercial_settings`. |
| F1-E2-T10 | Recriar view `dashboard_metrics` **org-scoped** (§4.8) | DB | P | F1-E2-T1 | Suíte prova que `dashboard_metrics` só retorna dados da org do chamador. |

**F1-E3 — Substrato inbound + agente SDR lean** *(R6, R8)* — cria §4.4 (filas), §4.7 (webhook)
| ID | Título | Camada | Esf. | Dep | AC |
|----|--------|--------|------|-----|----|
| F1-E3-T1 | Criar filas `message_grouping_queue`/`sdr_processing_queue`/`send_queue` (+org_id, RPCs de claim) | DB | M | F0-E1-T2 | Claim atômico nunca devolve job de outra org. |
| F1-E3-T2 | Portar `message-grouper`+`trigger-sdr-agent`+`whatsapp-sender` (+org_id) | edge | M | F1-E3-T1 | Mensagens agrupadas e enfileiradas org-scoped. |
| F1-E3-T3 | **Branch único** no `evolution-webhook` por `whatsapp_ai_config.is_active`+`working_hours` *(R6)* | edge | M | F1-E3-T1,T2 | Teste prova que nunca rodam dois webhooks e o roteamento respeita `is_active`/`working_hours`. |
| F1-E3-T4 | Preparar receiver `zernio-webhook` (inbound+status+read, todos canais); **validar assinatura antes de expor** *(R15)* | edge | M | F0-E3-T3, F1-E3-T1 | Ingere e roteia; endpoint fechado até assinatura confirmada. |
| F1-E3-T5 | Mapear `conversations`/`messages`/`nina_context` → `whatsapp_*` (`direction in/out`, `provider_message_id`) + `agent_context jsonb` | DB/edge | M | F1-E3-T2 | Agente lê/escreve estado em `whatsapp_*` org-scoped, sem `nina_context`. |
| F1-E3-T6 | Reimplementar **`sdr-agent` lean** (~600-800 ln): loop fan-out+multi-turn (máx 3 passes), `QUOTE_TOOL_NAMES`→`quote-engine`, auto-resolução de `quote_id`/`product_id` alucinado, guards `BUY/PAY/PROMISE`; **descartar** agendamento/multi-agente/TTS/image-gen/legado consultivo | edge | G *(maior bloco)* | F1-E1, F1-E2, F1-E3-T1,T2,T5 | Agente completa busca→orçamento→PDF end-to-end via Gemini. |
| F1-E3-T7 | Respeitar `whatsapp_ai_config.model` (sem hardcode); default Gemini via `ai-gateway.ts` *(R8)* | edge | P | F1-E3-T6 | Trocar `model` muda o provider, sem valor hardcoded. |
| F1-E3-T8 | Outbound do SDR **via `resolveTransport().send()`**; Fase 1 resolve `EvolutionTransport` | edge | P | F0-E3-T4,T5, F1-E3-T6 | O demo "5 sacos" envia pela fábrica resolvendo `EvolutionTransport`, provado por teste. |

**F1-E4 — Kanban automático (quote→deal + auto-move IA)** *(quick wins)* — cria §4.3
| ID | Título | Camada | Esf. | Dep | AC |
|----|--------|--------|------|-----|----|
| F1-E4-T1 | Migration `deals.quote_id` + `whatsapp_ai_config.quote_stage_map` | DB | P | F1-E2-T1 | Coluna/mapa criados; um quote referencia no máximo um deal. |
| F1-E4-T2 | Trigger `tg_quote_to_deal_stage()` (§4.3) *(quick win)* | DB | P | F1-E4-T1 | Mudar `quotes.status` cria/move o deal atomicamente sem duplicar. |
| F1-E4-T3 | **Ligar o motor órfão `process-automation`** (action `move_deal_stage`) via gatilho *(quick win)* | edge/DB | P | — | `process-automation` passa a ser invocado e `move_deal_stage` executa. |
| F1-E4-T4 | Edge `zernio-deal-autopilot`: contexto (`whatsapp_messages`/BANT), `callAiJson` `{suggested_stage_id, confidence, reason}`, reusa `move_deal_stage`; **auditoria** em `automation_logs` | edge | M | F1-E4-T2,T3 | Auto-move grava sugestão+confiança+razão e só move acima do threshold. |
| F1-E4-T5 | Gatilhos: trigger `AFTER INSERT ON whatsapp_messages` (`pg_net`) + `pg_cron` p/ deals `open` parados + hook em `generate-conversation-summary` | DB/edge | M | F1-E4-T4 | Deal parado é reavaliado por cron; nova mensagem dispara reavaliação. |

### FASE 2 — Conectar Zernio (Embedded Signup) + templates + broadcast
**Saída:** conectar número por Embedded Signup 1-clique; criar→validar→submeter→aprovar template via Zernio; disparar broadcast com template aprovado para N destinatários sem corrida; webhook popula `message_events` com custo/entrega casados ao `providerMessageId`.

**F2-E1 — Conexão Zernio (Embedded Signup)** *(R15)* — cria §4.4 (creds vivas)
| ID | Título | Camada | Esf. | Dep | AC |
|----|--------|--------|------|-----|----|
| F2-E1-T1 | UI "Conectar Zernio" 1-clique (`getConnectUrl()`) + opção headless `POST /connect/connect-whatsapp-credentials` | front/edge | M | F0-E3-T3 | Owner/admin conecta em 1 clique e `zernio_connections` é populado (cifrado). |
| F2-E1-T2 | Persistir `zernio_account_id`/`phone_number_id`/`channel`/`is_active` e ativar `provider_type='zernio'` | DB/edge | P | F2-E1-T1 | Número conectado vira instance `'zernio'` pronto para enviar. |
| F2-E1-T3 | Runbook de migração números Evolution→Zernio (corte por org, re-onboarding) *(R15)* | infra | M | F2-E1-T1,T2 | Flag por org alterna o transporte sem downtime perceptível. |

**F2-E2 — Templates via Zernio** — cria §4.4 (templates)
| ID | Título | Camada | Esf. | Dep | AC |
|----|--------|--------|------|-----|----|
| F2-E2-T1 | Tabela-espelho `templates` (+org_id, RLS); **descartar** `meta_templates` duplicado | DB | P | F0-E1-T2 | Isolamento coberto; sem tabela `meta_templates`. |
| F2-E2-T2 | Validação local `templateValidation.ts`/`spamWords.ts`/`metaLanguages.ts` (client-side) | front | P | — | Template inválido bloqueado no cliente antes da submissão. |
| F2-E2-T3 | Wizard + preview (`Step*.tsx`, `WhatsAppBubble/Buttons/Preview`) em `/whatsapp/templates/new` | front | M | F2-E2-T2 | Usuário monta template com preview fiel. |
| F2-E2-T4 | Submissão/listagem via Zernio (`submit-template`→endpoint; `GET /whatsapp/get-whatsapp-templates`); tratar nome duplicado (`error_subcode 2388024`) | edge | M | F2-E2-T1 | Submeter cria no Zernio e grava status no espelho. |
| F2-E2-T5 | `sync-template-status` (org-aware, cron 15min) | edge | P | F2-E2-T4 | Aprovação/quality refletidos em ≤15min. |
| F2-E2-T6 | `generate-templates-from-copy` via `_shared/ai-gateway.ts` | edge | P | F2-E2-T2 | Gera rascunho via Gemini pelo gateway. |

**F2-E3 — Transporte oficial (Zernio primário; Meta/Evolution legado)**
| ID | Título | Camada | Esf. | Dep | AC |
|----|--------|--------|------|-----|----|
| F2-E3-T1 | `ZernioTransport.send(kind:"template")` completo (variáveis por usuário, `headerMedia`, `mediaByUrl`) | edge | M | F0-E3-T4, F2-E2-T5 | Envio de **template aprovado** retorna `providerMessageId` não-nulo. |
| F2-E3-T2 | (Legado) `MetaCloudTransport` (`send-meta-message`, `meta_connections` decifrado, Graph `v22.0`) | edge | M | F0-E3-T1,T8 | Fallback envia via Cloud API quando a org ainda não migrou. |

**F2-E4 — Broadcast via Zernio** *(dep forte: template aprovado + transporte)* — cria §4.4 (broadcast)
| ID | Título | Camada | Esf. | Dep | AC |
|----|--------|--------|------|-----|----|
| F2-E4-T1 | Criar `broadcast_campaigns`/`broadcast_recipients`/`dispatch_profiles` (+org_id, RLS; seeds Conservador/Moderado/Agressivo); **deprecar** `campaigns`/`campaign_recipients` | DB | M | F0-E1-T2 | Isolamento coberto; perfis semeados. |
| F2-E4-T2 | Disparo via `POST /broadcasts/create-broadcast` (100/req); manter local só cadência/aquecimento/`dispatch_profiles` | edge | M | F2-E3-T1, F2-E4-T1 | Broadcast com **template aprovado** envia p/ N destinatários sem corrida. |
| F2-E4-T3 | Spintax (`src/lib/spintax.ts`) integrado *(quick win)* | edge/front | P | F2-E4-T2 | Variação spintax aplicada por destinatário. |
| F2-E4-T4 | Enforcement `usePermission` "member não dispara broadcast" (RLS/edge + UI) *(R11)* | edge/front | P | F0-E6-T2 | Member recebe 403; owner/admin dispara. |
| F2-E4-T5 | Deprecar `campaign-dispatcher` | edge | P | F2-E4-T2 | Some dos call-sites; disparo 100% pelo novo caminho. |

**F2-E5 — Webhook único de status/custo (Zernio)** *(R15)* — completa §4.7
| ID | Título | Camada | Esf. | Dep | AC |
|----|--------|--------|------|-----|----|
| F2-E5-T1 | Confirmar/validar esquema de assinatura (HMAC) na doc **antes** de expor | edge/infra | P | — | Assinatura documentada e verificada (constant-time) ou endpoint fechado. |
| F2-E5-T2 | `zernio-webhook` status/read/inbound: `verifyHmac` + upsert `message_events onConflict(message_id,status)`; capturar `pricing_amount numeric(10,6)` | edge | M | F2-E5-T1 | Webhook valida assinatura e popula `message_events` com custo/entrega. |
| F2-E5-T3 | Casar `providerMessageId` do envio com `message_events` | edge | P | F2-E5-T2, F2-E3-T1 | Cada envio tem status/custo casados pelo `providerMessageId`. |

### FASE 3 — Garimpos P1
**Saída:** cada feature roda org-scoped com teste de isolamento; DNA gera JSONL a partir de conversas anonimizadas; busca responde "o que o cliente falou sobre preço?"; estourar o cap de custo bloqueia + alerta admin.

**F3-E1 — Fireflies-import** *(quick win)*
| ID | Título | Camada | Esf. | Dep | AC |
|----|--------|--------|------|-----|----|
| F3-E1-T1 | Secret Fireflies + edge `import-fireflies` (GraphQL + dedup) org-aware no pipeline de atas | edge/infra | M | F0-E1-T2 | Importar transcrição cria ata org-scoped sem duplicar. |

**F3-E2 — Busca FTS + Q&A de reuniões** *(quick win)*
| ID | Título | Camada | Esf. | Dep | AC |
|----|--------|--------|------|-----|----|
| F3-E2-T1 | Migration `fts tsvector` pt-BR + índice GIN sobre atas/transcrições | DB | P | — | Busca FTS pt-BR retorna atas org-scoped. |
| F3-E2-T2 | Edge `ask-meetings` (LLM sobre resultados FTS via `ai-gateway`) | edge | M | F3-E2-T1, F3-E4-T1 | Responde citando atas, sobre conteúdo anonimizado. |

**F3-E3 — Cap/governança de custo LLM** *(quick win / semente billing)* — cria §4.5 (`llm_usage`)
| ID | Título | Camada | Esf. | Dep | AC |
|----|--------|--------|------|-----|----|
| F3-E3-T1 | Tabela `llm_usage` + `llm-cost.server.ts` org-scoped | DB/edge | P | F0-E1-T2 | Cada chamada de IA registra custo atribuído à org. |
| F3-E3-T2 | Guard de cap por org (bloqueia + alerta admin) | edge | P | F3-E3-T1 | Estourar o cap bloqueia a chamada e notifica owner/admin. |

**F3-E4 — Bloco DNA de vendas (anonimização→DNA→export)**
| ID | Título | Camada | Esf. | Dep | AC |
|----|--------|--------|------|-----|----|
| F3-E4-T1 | `anonymize.server.ts` (função pura + testes) nos pontos de ingestão *(quick win, pré-req IA sobre conversa real)* | edge | P | — | PII removida antes de LLM; testes passam. |
| F3-E4-T2 | Fila durável (`claim_pending_jobs`) org-scoped | DB/edge | M | F0-E1-T2 | Jobs pesados via fila org-scoped, claim atômico sem cruzar org. |
| F3-E4-T3 | Motor de DNA (objeções+win-rate, antipadrões n-gram+lift, score/vendedor) org-scoped (§4.5) | edge/DB | G | F3-E4-T1,T2 | Gera relatório por vendedor sobre conversas anonimizadas. |
| F3-E4-T4 | Export fine-tune (system_prompt+few-shot+RAG, **JSONL OpenAI/Gemini**) | edge | M | F3-E4-T1,T3 | Gera JSONL válido a partir de conversas anonimizadas. |

**F3-E5 — RFV + churn** — cria §4.5 (`rfv_scores`)
| ID | Título | Camada | Esf. | Dep | AC |
|----|--------|--------|------|-----|----|
| F3-E5-T1 | **Decisão:** definir "transação" (won-deal vs faturamento) antes de codar RFV | infra/decisão | P | — | Decisão registrada e mapeada à fonte concreta. |
| F3-E5-T2 | Motor RFV (`calculate_rfv`, NTILE adaptativo, 11 segmentos `segmentRules.ts`) org-scoped | DB/edge | M | F3-E5-T1 | Cada contato recebe o segmento correto sobre a fonte definida. |
| F3-E5-T3 | `analyze-churn` (tool-calling estruturado) org-scoped | edge | M | F3-E5-T2 | Risco de churn explicável por segmento. |
| F3-E5-T4 | Wizard import CSV/XLSX (`ImportWizard`) — enabler RFV | front | P | — | Importa transações mapeadas org-scoped. |

**F3-E6 — BYOK multi-provider IA** *(R8)*
| ID | Título | Camada | Esf. | Dep | AC |
|----|--------|--------|------|-----|----|
| F3-E6-T1 | Abstração multi-provider (Claude/OpenAI/Gemini) BYOK sobre `ai-gateway.ts`; `store-api-key` cifrado por org | edge/DB | M | F0-E2-T2 | Org configura provider/chave própria; chamadas respeitam a config (default Gemini). |

### FASE 4 — Garimpos P2 + Billing
**Saída:** org tem plano/limite de IA e disparo aplicado; estourar o cap bloqueia + alerta; flows conversacionais passam por hardening de RLS antes de uso real; dashboards de ROI oficial populados pelo canal da Fase 2.

**F4-E1 — Analytics/ROI oficial (destravado pela Fase 2)**
| ID | Título | Camada | Esf. | Dep | AC |
|----|--------|--------|------|-----|----|
| F4-E1-T1 | Dashboard analytics/custos WhatsApp oficial (sobre `message_events`/pricing) org-scoped | front/edge | G | F2-E5-T3 | Dashboard mostra custo/entrega por período, escopo da org. |
| F4-E1-T2 | ROI por campanha (custo por resultado) | front/edge | M | F4-E1-T1 | Campanha exibe custo por resultado casado a deals/won org-scoped. |

**F4-E2 — Motor de flows conversacionais xyflow** *(épico — R13)*
| ID | Título | Camada | Esf. | Dep | AC |
|----|--------|--------|------|-----|----|
| F4-E2-T1 | **Hardening multi-tenant por `org_id`** do `flow-executor` (origem RLS `USING(true)`) *(R13)* | DB | M | — | Flows/nós/edges com RLS org-scoped e teste de isolamento verde. |
| F4-E2-T2 | Motor visual xyflow + `flow-executor` (multi-turno `wait_for_reply`) org-aware | edge/front | G | F4-E2-T1 | Flow no-code executa multi-turno org-scoped sem vazamento. |

**F4-E3 — Utilitários P2**
| ID | Título | Camada | Esf. | Dep | AC |
|----|--------|--------|------|-----|----|
| F4-E3-T1 | TTS WhatsApp + `voice_profiles` | edge | M | — | Envia áudio TTS por perfil de voz org-scoped. |
| F4-E3-T2 | TipTap reescrita inline por IA (slash-command) | front | M | — | Editor reescreve trecho selecionado via IA. |
| F4-E3-T3 | Sync Google Calendar via iCal | edge | P | — | Eventos sincronizam org-scoped. |
| F4-E3-T4 | Notificações Slack — verificar overlap com `slack-connect`/`slack-send-test` | edge | P | — | Notificação dispara sem duplicar a integração existente. |
| F4-E3-T5 | Geração de campanha por segmento RFV (`generate-campaign`) | edge | P | F3-E5-T2 | Gera campanha direcionada por segmento org-scoped. |
| F4-E3-T6 | fecha+ templates visuais de proposta + "hot zones" | front | M | — | Proposta usa template visual com hot zones rastreáveis. |

**F4-E4 — Billing/quotas** *(R9)*
| ID | Título | Camada | Esf. | Dep | AC |
|----|--------|--------|------|-----|----|
| F4-E4-T1 | Modelo de planos/quotas (`organizations.plan` → limites: IA, disparo, assentos) | DB | M | F3-E3-T1 | O plano define limites aplicáveis e consultáveis. |
| F4-E4-T2 | Metering (uso IA/disparo por org, ancorado em `llm_usage`+`message_events`) | edge | M | F4-E4-T1, F3-E3-T1, F2-E5-T2 | Uso agregado por org disponível para cobrança. |
| F4-E4-T3 | Stripe (checkout/portal/webhooks) + `verify_jwt` no `config.toml` | edge/front | G | F4-E4-T1 | Org assina plano e o webhook Stripe atualiza status. |
| F4-E4-T4 | Enforcement de quota: estourar cap bloqueia + alerta admin | edge | M | F4-E4-T2,T3 | Exceder o limite bloqueia a ação (IA/disparo) e notifica owner/admin. |

---

## 6. Ordem de execução recomendada e quick wins

### Caminho crítico (linha do tempo)
```
FASE 0 (bloqueante)  →  FASE 1 (demo "5 sacos")  →  FASE 2 (canal oficial)  →  FASE 3 (garimpo P1)  →  FASE 4 (P2 + billing)
   isolamento+cifra        SDR+catálogo+HITL          Zernio+templates+broadcast    DNA/RFV/reuniões          analytics/flows/SaaS
   +transporte+onboard     +Kanban auto (Evolution)   (migra Evolution→Zernio)
```

**Sequência dentro da Fase 0 (dependências internas):**
`F0-E1-T1` (harness) → `F0-E2` (cifra) → `F0-E3-T1..T3` (transport + `zernio_connections`) em paralelo com `F0-E1-T2..T6` (suíte de isolamento + CI gate). `F0-E4` (onboarding) e `F0-E5` (rebrand) rodam em paralelo. **Nada da Fase 1 começa antes do CI gate de isolamento (`F0-E1-T6`) estar verde.**

**Sequência dentro da Fase 1:**
`F1-E1` (catálogo) e `F1-E2` (orçamento) são pré-requisitos do `F1-E3-T6` (`sdr-agent`). `F1-E4` (Kanban) depende de `F1-E2-T1` (quotes). O outbound (`F1-E3-T8`) fecha o loop end-to-end resolvendo `EvolutionTransport`.

### Três dependências fortes (verificação)
- **Transporte antes do outbound do SDR:** `F1-E3-T8` → `F0-E3-T4`/`F0-E3-T5`. Fase 1 = `EvolutionTransport` (números existentes); Zernio ao ar na Fase 2 (`F2-E1`).
- **Template aprovado + transporte antes do broadcast:** `F2-E4-T2` → `F2-E3-T1` → `F2-E2-T5`.
- **Isolamento por org antes de empilhar features:** `F0-E1` (suíte + CI gate) precede toda tabela nova das Fases 1-4; leaks conhecidos fechados: `F1-E2-T4` (`.eq('id',1)`), `F1-E2-T10` (`dashboard_metrics`), `F4-E2-T1` (`flow-executor` `USING(true)`).

### Quick wins (valor cedo, na fase certa)
`F1-E1-T5` CSV-mapper por IA · `F1-E4-T2` trigger Kanban `tg_quote_to_deal_stage` · `F1-E4-T3` ligar `process-automation` órfão · `F2-E4-T3` spintax · `F3-E1-T1` Fireflies-import · `F3-E2` busca FTS+Q&A de reuniões · `F3-E3` cap de custo LLM · `F3-E4-T1` anonimização LGPD.

**Primeiro valor demonstrável:** fim da Fase 1 — o fluxo "5 sacos de cimento → orçamento com PDF → card no Kanban" já roda sobre os números Evolution existentes, sem depender da migração Zernio. Isso desacopla a entrega do diferencial do risco de fornecedor (R14/R15).

---

## 7. Riscos que gateiam execução

> Registro completo em `ZERNIO_CONVERGENCE_MAP.md §6`. Aqui, os **cinco que travam fases** e o **gate concreto** de cada um.

| Risco | Por que trava | Gate (o que precisa estar verdadeiro para prosseguir) | Onde |
|---|---|---|---|
| **Testes ≈ 0** (só `src/test/example.test.ts`) | Multi-tenant sem suíte de isolamento = vazamento cross-org silencioso ao empilhar features; RLS permissiva combina por OR (armadilha #1 da §4.0). | `F0-E1` completa: suíte `seedTwoOrgs()` prova não-vazamento em ≥10 tabelas-núcleo E roda como **gate bloqueante no CI** (`F0-E1-T6`) antes de qualquer tabela nova. | §4.0, F0-E1 |
| **R14 — Lock-in / ponto único Zernio** | Toda a mensageria num fornecedor único e novo; indisponibilidade Zernio = mensageria zero. | `_shared/transport.ts` com fábrica provider-agnostic e `EvolutionTransport`/`MetaCloudTransport` **funcionais como fallback** (`F0-E3-T5`, `F2-E3-T2`); Fase 1 opera 100% sobre Evolution — Zernio não é caminho único até estar provado. | §4.6, F0-E3, F2-E3 |
| **R15 — Assinatura do webhook / migração de números** | Slug de `send` (`POST /messages/send-message`) é **hipótese**; esquema HMAC do webhook **não consta nas fontes**. Expor webhook sem verificar assinatura = ingestão forjável. | Confirmar na doc de zernio.com o slug de send e o HMAC (`F2-E5-T1`) **antes** de expor `zernio-webhook` em produção; até lá validar por `webhook_secret` constant-time e manter endpoint fechado (`F1-E3-T4`). Runbook de corte Evolution→Zernio por org (`F2-E1-T3`). Confirmados verbatim: `GET /whatsapp/get-whatsapp-templates`, `POST /broadcasts/create-broadcast`, `GET /messages/list-inbox-conversations`, `GET /whatsapp-flows/list-whatsapp-flows`. | §4.6, §4.7, F2-E5 |
| **R7 — Segredos em texto plano** | `whatsapp_instances.api_key`/`org_secrets`/tokens hoje plaintext; cifrar depois do 1º cadastro real com service-role torna tokens irrecuperáveis se a chave rotacionar. | `ENCRYPTION_KEY` (32B) criado e `_shared/crypto.ts` com round-trip testado (`F0-E2`) **antes** do 1º cadastro Zernio/WABA; segredos decifrados só nas edges. | §4.7, F0-E2 |
| **R5 — Singleton `app_settings (id=1)`** | O SDR e a busca leem config comercial de uma linha única global (`.eq('id',1)`) → vaza cross-tenant e intercala numeração de orçamento. | `org_commercial_settings(org_id)` criado, `next_quote_number` per-org, `tg_assign_quote_number` reescrito e **`grep ".eq('id',1)"` = 0** (`F1-E2-T3/T4`) antes do go-live multi-tenant do orçamento. | §4.2, §4.8, F1-E2 |

**Decisão em aberto que gateia a Fase 3 (não é risco, é escolha explícita):** definir o que é "transação" no RFV — `deals.status='won'` vs `quotes.status='paid'` (`F3-E5-T1`). Default recomendado: **won-deal**. Não codar RFV antes de registrar a decisão.

---

*Fim do Plano de Build. Arquitetura e racional: `ZERNIO_CONVERGENCE_MAP.md` (§0.0 transporte, §6 riscos). Rotas reais: `src/App.tsx`. Navegação: `src/components/layout/AppSidebar.tsx`.*
