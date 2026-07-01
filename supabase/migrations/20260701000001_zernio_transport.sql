-- ============================================================================
-- Migration: 20260701000001_zernio_transport.sql
-- FASE 0 — Fundação segura, multi-tenant e transporte Zernio
-- Épico F0-E3 (Transporte provider-agnostic + ZernioTransport PRIMÁRIO)
-- Spec: ZERNIO_BUILD_PLAN.md §4.4 (Mensageria Zernio), §4.6 (transport), §4.7 (segredos)
--
-- O que faz (parte SQL do épico; transport.ts/crypto.ts/config.toml são edge/config, fora daqui):
--   (1) whatsapp_instances.provider_type passa a aceitar 'zernio' e vira DEFAULT 'zernio'.
--       provider_type é TEXT (não enum), sem CHECK no schema real → cria-se o CHECK
--       com os 4 valores canônicos. Zernio é o transporte PRIMÁRIO (§0.0);
--       official/evolution_* = legado/fallback atrás de resolveTransport().
--   (2) whatsapp_instances.meta_connection_id (legado, nullable) garantido se não existir.
--   (3) zernio_connections (NOVO) — conexões Zernio por org (embedded signup 1-clique).
--       api_key_encrypted = ciphertext AES-GCM (a cifra é feita na EDGE via _shared/crypto.ts;
--       aqui é só a coluna). RLS 4-policy: leitura = membro da org; escrita = owner/admin.
--
-- Base verificada em flowcrm-remix-20-04/.lovable/consolidated_schema.sql:
--   whatsapp_instances.provider_type TEXT NOT NULL DEFAULT 'evolution_self_hosted'
--     (SEM enum, SEM CHECK, SEM meta_connection_id no schema real — linha 592)
--   helpers: public.user_belongs_to_org(uuid,uuid), public.has_role(uuid,uuid,app_role)
--   enum:    public.app_role = ('owner','admin','member')
--   trigger: public.update_updated_at_column()
-- Nenhuma extensão nova é necessária (gen_random_uuid é builtin; cifra AES-GCM é na edge).
-- ============================================================================

-- ----------------------------------------------------------------------------
-- (1) provider_type: aceitar 'zernio' + DEFAULT 'zernio'
--     provider_type é TEXT (não enum) → (re)criar CHECK com os 4 valores canônicos.
--     Assunção: nenhuma linha existente possui provider_type fora do conjunto
--     ('official','evolution_self_hosted','evolution_cloud','zernio'). O ADD CONSTRAINT
--     valida os dados existentes; se houver valor legado fora do set, ajuste os dados antes.
-- ----------------------------------------------------------------------------
ALTER TABLE public.whatsapp_instances
  ALTER COLUMN provider_type SET DEFAULT 'zernio';

ALTER TABLE public.whatsapp_instances
  DROP CONSTRAINT IF EXISTS wa_provider_chk;

ALTER TABLE public.whatsapp_instances
  ADD CONSTRAINT wa_provider_chk
  CHECK (provider_type IN ('official', 'evolution_self_hosted', 'evolution_cloud', 'zernio'));

-- ----------------------------------------------------------------------------
-- (2) meta_connection_id (legado, nullable) — garantir se não existir.
--     Sem FK: public.meta_connections é [net-new no FlowCRM] (§4.4) e NÃO existe na base
--     nem é criada aqui — uma FK falharia. A FK p/ meta_connections(id) ON DELETE SET NULL
--     fica diferida para a migration que criar meta_connections.
-- ----------------------------------------------------------------------------
ALTER TABLE public.whatsapp_instances
  ADD COLUMN IF NOT EXISTS meta_connection_id uuid;

-- ----------------------------------------------------------------------------
-- (3) zernio_connections — conexões Zernio por org (transporte primário)
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.zernio_connections (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  org_id            uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  label             text NOT NULL,
  zernio_account_id text NOT NULL,                    -- conta Zernio (embedded signup)
  phone_number_id   text,                             -- número/canal conectado (resolve org no webhook)
  channel           text NOT NULL DEFAULT 'whatsapp', -- whatsapp|instagram|messenger|telegram|...
  api_key_encrypted text NOT NULL,                    -- sk_<64hex> cifrado AES-GCM (ENCRYPTION_KEY); cifra/decifra só na edge
  is_active         boolean NOT NULL DEFAULT true,
  created_at        timestamptz NOT NULL DEFAULT now(),
  updated_at        timestamptz NOT NULL DEFAULT now(),
  UNIQUE (org_id, zernio_account_id, phone_number_id)
);

CREATE INDEX IF NOT EXISTS idx_zernio_connections_org_id
  ON public.zernio_connections (org_id);
CREATE INDEX IF NOT EXISTS idx_zernio_connections_phone_number_id
  ON public.zernio_connections (phone_number_id);

-- updated_at automático (convenção do FlowCRM)
DROP TRIGGER IF EXISTS update_zernio_connections_updated_at ON public.zernio_connections;
CREATE TRIGGER update_zernio_connections_updated_at
  BEFORE UPDATE ON public.zernio_connections
  FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();

-- RLS
ALTER TABLE public.zernio_connections ENABLE ROW LEVEL SECURITY;

-- SELECT: qualquer membro da org
DROP POLICY IF EXISTS "zernio_connections_select" ON public.zernio_connections;
CREATE POLICY "zernio_connections_select" ON public.zernio_connections
  FOR SELECT TO authenticated
  USING (public.user_belongs_to_org(auth.uid(), org_id));

-- INSERT: escrita privilegiada — owner/admin
DROP POLICY IF EXISTS "zernio_connections_insert" ON public.zernio_connections;
CREATE POLICY "zernio_connections_insert" ON public.zernio_connections
  FOR INSERT TO authenticated
  WITH CHECK (
    public.has_role(auth.uid(), org_id, 'owner')
    OR public.has_role(auth.uid(), org_id, 'admin')
  );

-- UPDATE: owner/admin
DROP POLICY IF EXISTS "zernio_connections_update" ON public.zernio_connections;
CREATE POLICY "zernio_connections_update" ON public.zernio_connections
  FOR UPDATE TO authenticated
  USING (
    public.has_role(auth.uid(), org_id, 'owner')
    OR public.has_role(auth.uid(), org_id, 'admin')
  )
  WITH CHECK (
    public.has_role(auth.uid(), org_id, 'owner')
    OR public.has_role(auth.uid(), org_id, 'admin')
  );

-- DELETE: owner/admin
DROP POLICY IF EXISTS "zernio_connections_delete" ON public.zernio_connections;
CREATE POLICY "zernio_connections_delete" ON public.zernio_connections
  FOR DELETE TO authenticated
  USING (
    public.has_role(auth.uid(), org_id, 'owner')
    OR public.has_role(auth.uid(), org_id, 'admin')
  );

COMMENT ON TABLE public.zernio_connections IS
  'Conexões Zernio (transporte PRIMÁRIO, embedded signup). Escrita restrita a owner/admin. api_key_encrypted = ciphertext AES-GCM decifrado só na edge — NUNCA trafega ao front.';
COMMENT ON COLUMN public.zernio_connections.api_key_encrypted IS
  'sk_<64hex> cifrado AES-GCM (secret ENCRYPTION_KEY, 32B). Cifra/decifra em _shared/crypto.ts. Front deve consumir via view sem esta coluna / column-privilege revogado.';
