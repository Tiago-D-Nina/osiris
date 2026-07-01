-- =============================================================================
-- FASE 1 / F1-E3-T1 (ZERNIO_BUILD_PLAN §4.4 — Filas inbound) — Substrato inbound
-- -----------------------------------------------------------------------------
-- Cria as 3 filas de mensageria org-scoped, adaptadas do SDR (ex-"nina"):
--   * message_grouping_queue  (ex message_grouping_queue) — debounce/agrupamento
--   * sdr_processing_queue     (RENOMEADA de nina_processing_queue)
--   * send_queue               (envio outbound)
-- Todas com schema canônico normalizado + org_id + RLS 4-policy.
-- Fornece a RPC de claim atômico `claim_pending_jobs(p_queue,p_org_id,p_limit)`
-- (SECURITY DEFINER, service-role, FOR UPDATE SKIP LOCKED, filtrada por org).
-- Nomenclatura: 'nina' -> 'sdr'. Funções-base usadas: user_belongs_to_org(2).
-- Enum app_role = (owner,admin,member). Tenancy real = profiles.org_id.
-- =============================================================================

create extension if not exists pgcrypto;   -- gen_random_uuid()

-- -----------------------------------------------------------------------------
-- Schema canônico de fila (idêntico nas 3), repetido por tabela (sem "template"
-- em DDL), mantendo idempotência (create table if not exists / drop policy if
-- exists). Colunas:
--   id, org_id, status, payload, attempts, scheduled_at, claimed_at, error, created_at
-- -----------------------------------------------------------------------------

-- ============================ message_grouping_queue =========================
create table if not exists public.message_grouping_queue (
  id           uuid primary key default gen_random_uuid(),
  org_id       uuid not null references public.organizations(id) on delete cascade,
  status       text not null default 'pending'
               check (status in ('pending','running','done','failed')),
  payload      jsonb not null default '{}'::jsonb,
  attempts     integer not null default 0,
  scheduled_at timestamptz not null default now(),  -- debounce: producer usa now()+interval
  claimed_at   timestamptz,
  error        text,
  created_at   timestamptz not null default now()
);

alter table public.message_grouping_queue enable row level security;

-- índice de claim: só linhas pendentes, ordenadas por janela de agendamento.
create index if not exists idx_mgq_claim
  on public.message_grouping_queue (org_id, scheduled_at, created_at)
  where status = 'pending';

drop policy if exists "mgq_select" on public.message_grouping_queue;
create policy "mgq_select" on public.message_grouping_queue
  for select to authenticated
  using (public.user_belongs_to_org(auth.uid(), org_id));

drop policy if exists "mgq_insert" on public.message_grouping_queue;
create policy "mgq_insert" on public.message_grouping_queue
  for insert to authenticated
  with check (public.user_belongs_to_org(auth.uid(), org_id));

drop policy if exists "mgq_update" on public.message_grouping_queue;
create policy "mgq_update" on public.message_grouping_queue
  for update to authenticated
  using (public.user_belongs_to_org(auth.uid(), org_id))
  with check (public.user_belongs_to_org(auth.uid(), org_id));

drop policy if exists "mgq_delete" on public.message_grouping_queue;
create policy "mgq_delete" on public.message_grouping_queue
  for delete to authenticated
  using (public.user_belongs_to_org(auth.uid(), org_id));

-- ============================ sdr_processing_queue ===========================
create table if not exists public.sdr_processing_queue (
  id           uuid primary key default gen_random_uuid(),
  org_id       uuid not null references public.organizations(id) on delete cascade,
  status       text not null default 'pending'
               check (status in ('pending','running','done','failed')),
  payload      jsonb not null default '{}'::jsonb,
  attempts     integer not null default 0,
  scheduled_at timestamptz not null default now(),
  claimed_at   timestamptz,
  error        text,
  created_at   timestamptz not null default now()
);

alter table public.sdr_processing_queue enable row level security;

create index if not exists idx_spq_claim
  on public.sdr_processing_queue (org_id, scheduled_at, created_at)
  where status = 'pending';

drop policy if exists "spq_select" on public.sdr_processing_queue;
create policy "spq_select" on public.sdr_processing_queue
  for select to authenticated
  using (public.user_belongs_to_org(auth.uid(), org_id));

drop policy if exists "spq_insert" on public.sdr_processing_queue;
create policy "spq_insert" on public.sdr_processing_queue
  for insert to authenticated
  with check (public.user_belongs_to_org(auth.uid(), org_id));

drop policy if exists "spq_update" on public.sdr_processing_queue;
create policy "spq_update" on public.sdr_processing_queue
  for update to authenticated
  using (public.user_belongs_to_org(auth.uid(), org_id))
  with check (public.user_belongs_to_org(auth.uid(), org_id));

drop policy if exists "spq_delete" on public.sdr_processing_queue;
create policy "spq_delete" on public.sdr_processing_queue
  for delete to authenticated
  using (public.user_belongs_to_org(auth.uid(), org_id));

-- ================================= send_queue ================================
create table if not exists public.send_queue (
  id           uuid primary key default gen_random_uuid(),
  org_id       uuid not null references public.organizations(id) on delete cascade,
  status       text not null default 'pending'
               check (status in ('pending','running','done','failed')),
  payload      jsonb not null default '{}'::jsonb,
  attempts     integer not null default 0,
  scheduled_at timestamptz not null default now(),
  claimed_at   timestamptz,
  error        text,
  created_at   timestamptz not null default now()
);

alter table public.send_queue enable row level security;

create index if not exists idx_sq_claim
  on public.send_queue (org_id, scheduled_at, created_at)
  where status = 'pending';

drop policy if exists "sq_select" on public.send_queue;
create policy "sq_select" on public.send_queue
  for select to authenticated
  using (public.user_belongs_to_org(auth.uid(), org_id));

drop policy if exists "sq_insert" on public.send_queue;
create policy "sq_insert" on public.send_queue
  for insert to authenticated
  with check (public.user_belongs_to_org(auth.uid(), org_id));

drop policy if exists "sq_update" on public.send_queue;
create policy "sq_update" on public.send_queue
  for update to authenticated
  using (public.user_belongs_to_org(auth.uid(), org_id))
  with check (public.user_belongs_to_org(auth.uid(), org_id));

drop policy if exists "sq_delete" on public.send_queue;
create policy "sq_delete" on public.send_queue
  for delete to authenticated
  using (public.user_belongs_to_org(auth.uid(), org_id));

-- =============================================================================
-- RPC: claim_pending_jobs — claim atômico org-scoped para qualquer das 3 filas.
-- Roda com service-role (RLS bypassada), por isso RECEBE e FILTRA por p_org_id
-- no corpo (convenção). p_queue é validado por whitelist (previne injeção via
-- identifier dinâmico). Usa FOR UPDATE SKIP LOCKED para claim concorrente seguro:
-- marca status='running', claimed_at=now(), attempts+1 e retorna as linhas.
-- =============================================================================
create or replace function public.claim_pending_jobs(
  p_queue  text,
  p_org_id uuid,
  p_limit  integer default 10
)
returns table (
  id           uuid,
  org_id       uuid,
  status       text,
  payload      jsonb,
  attempts     integer,
  scheduled_at timestamptz,
  claimed_at   timestamptz,
  error        text,
  created_at   timestamptz
)
language plpgsql
security definer
set search_path = public
as $fn$
declare
  v_table text;
begin
  if p_org_id is null then
    raise exception 'claim_pending_jobs: p_org_id is required';
  end if;

  -- whitelist estrita das filas conhecidas (identificador não pode vir livre)
  if p_queue not in ('message_grouping_queue','sdr_processing_queue','send_queue') then
    raise exception 'claim_pending_jobs: invalid queue %', p_queue;
  end if;
  v_table := p_queue;

  return query execute format($q$
    with cte as (
      select q.id
      from public.%1$I q
      where q.org_id = $1
        and q.status = 'pending'
        and (q.scheduled_at is null or q.scheduled_at <= now())
      order by q.scheduled_at asc nulls first, q.created_at asc
      for update skip locked
      limit $2
    )
    update public.%1$I t
    set status     = 'running',
        claimed_at = now(),
        attempts   = t.attempts + 1
    where t.id in (select id from cte)
    returning t.id, t.org_id, t.status, t.payload, t.attempts,
              t.scheduled_at, t.claimed_at, t.error, t.created_at
  $q$, v_table)
  using p_org_id, greatest(coalesce(p_limit, 10), 0);
end;
$fn$;

-- claim é operação de service-role: não expor ao cliente (confia em p_org_id).
revoke all on function public.claim_pending_jobs(text, uuid, integer) from public;
revoke all on function public.claim_pending_jobs(text, uuid, integer) from anon;
revoke all on function public.claim_pending_jobs(text, uuid, integer) from authenticated;
grant execute on function public.claim_pending_jobs(text, uuid, integer) to service_role;