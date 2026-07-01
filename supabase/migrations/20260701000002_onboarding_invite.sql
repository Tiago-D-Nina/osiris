-- ============================================================
-- Zernio — Migration: Onboarding por convite (multi-tenant real)
-- Fase 0 · F0-E4 (§4.8 do ZERNIO_BUILD_PLAN — single-tenant -> org-scoped)
-- ------------------------------------------------------------
-- O QUE FAZ:
--   1. Reescreve public.handle_new_user(): o novo signup passa a criar
--      APENAS a linha em public.profiles com org_id NULL (idempotente).
--      Remove o residuo single-tenant `SELECT id FROM organizations LIMIT 1`
--      e a auto-atribuicao de org/role. A org e definida DEPOIS, via
--      criar-org (create_organization_for_user) OU aceitar-convite.
--   2. Torna public.invitations resgatavel por link: adiciona `token`
--      (unico) e `expires_at`.
--   3. Adiciona public.accept_invitation(p_token) SECURITY DEFINER, que
--      vincula o usuario autenticado a org + papel definidos no convite.
--
--   NAO recria o trigger on_auth_user_created (ja existe no schema-base);
--   CREATE OR REPLACE FUNCTION basta para reapontar a logica.
-- ============================================================

-- pgcrypto declarado por convencao; o token usa gen_random_uuid() (core PG13+),
-- que resolve sem depender do schema onde o pgcrypto foi instalado.
create extension if not exists pgcrypto;

-- ------------------------------------------------------------
-- 1. handle_new_user: so cria/atualiza profiles (org_id fica NULL)
-- ------------------------------------------------------------
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  -- Cria o profile do novo usuario SEM org: a org vem depois via
  -- create_organization_for_user OU accept_invitation. Idempotente:
  -- re-execucao nao falha e NUNCA sobrescreve org_id/onboarding ja definidos.
  insert into public.profiles (id, email, name, avatar_url, onboarding_completed, onboarding_step)
  values (
    new.id,
    new.email,
    coalesce(
      new.raw_user_meta_data->>'full_name',
      new.raw_user_meta_data->>'name',
      split_part(new.email, '@', 1)
    ),
    new.raw_user_meta_data->>'avatar_url',
    false,
    1
  )
  on conflict (id) do update
    set email      = excluded.email,
        name       = coalesce(profiles.name, excluded.name),
        avatar_url = coalesce(excluded.avatar_url, profiles.avatar_url);
  -- org_id permanece NULL de proposito; nada de organizations/user_roles aqui.
  return new;
end;
$$;

-- ------------------------------------------------------------
-- 2. invitations resgatavel por token + validade
-- ------------------------------------------------------------
alter table public.invitations
  add column if not exists token text not null
  default (replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', ''));

alter table public.invitations
  add column if not exists expires_at timestamptz not null default (now() + interval '7 days');

create unique index if not exists invitations_token_key on public.invitations (token);
create index if not exists invitations_email_lower_idx on public.invitations (lower(email));

-- ------------------------------------------------------------
-- 3. accept_invitation(p_token): vincula user -> org + role
--    SECURITY DEFINER pois precisa LER o convite e ESCREVER user_roles/
--    profiles ANTES de o usuario pertencer a qualquer org (a RLS de
--    invitations exige user_belongs_to_org e bloquearia o convidado).
--    Roda como o usuario autenticado (auth.uid()), NAO como service-role:
--    a org e derivada do proprio convite (token = capacidade secreta) e
--    validada contra o e-mail do usuario — por isso nao recebe p_org_id.
-- ------------------------------------------------------------
create or replace function public.accept_invitation(p_token text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_email   text;
  v_inv     public.invitations%rowtype;
begin
  if v_user_id is null then
    raise exception 'accept_invitation: usuario nao autenticado';
  end if;

  select lower(email) into v_email from auth.users where id = v_user_id;

  select * into v_inv
  from public.invitations
  where token = p_token;

  if v_inv.id is null then
    raise exception 'accept_invitation: convite invalido';
  end if;

  if v_inv.accepted_at is not null then
    raise exception 'accept_invitation: convite ja utilizado';
  end if;

  if v_inv.expires_at is not null and v_inv.expires_at < now() then
    raise exception 'accept_invitation: convite expirado';
  end if;

  if lower(v_inv.email) is distinct from v_email then
    raise exception 'accept_invitation: convite emitido para outro e-mail';
  end if;

  -- papel do usuario na org (idempotente)
  insert into public.user_roles (user_id, org_id, role)
  values (v_user_id, v_inv.org_id, coalesce(v_inv.role, 'member'::app_role))
  on conflict (user_id, org_id) do update set role = excluded.role;

  -- org ativa do usuario
  update public.profiles set org_id = v_inv.org_id where id = v_user_id;

  -- marca o convite como aceito
  update public.invitations set accepted_at = now() where id = v_inv.id;

  return v_inv.org_id;
end;
$$;

revoke all on function public.accept_invitation(text) from public, anon;
grant execute on function public.accept_invitation(text) to authenticated;